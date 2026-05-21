"""
FurboFrontend — Flask web GUI for the FURBO robot-control framework.

Run from the FURBO root directory:
    python FurboFrontend/app.py [--os=windows|linux]

Or with any Python ≥ 3.9:
    python FurboFrontend/app.py          # defaults to Windows
    python FurboFrontend/app.py --os=linux
"""

import json
import os
import platform
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import zipfile
from io import BytesIO
from pathlib import Path

try:
    import yaml as _yaml
    _HAVE_YAML = True
except ImportError:
    _HAVE_YAML = False

from flask import Flask, Response, jsonify, render_template, request, send_file

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

BASE_DIR   = Path(__file__).parent.parent          # FURBO root
STATIC_DIR = Path(__file__).parent / "static"
TMPL_DIR   = Path(__file__).parent / "templates"

# CLI: python app.py [--os=windows|linux]
_os_arg = next((a for a in sys.argv[1:] if a.startswith("--os=")), None)
_os_val = _os_arg[5:].lower() if _os_arg else platform.system().lower()
IS_WINDOWS = _os_val == "windows"

app = Flask(
    __name__,
    static_folder=str(STATIC_DIR),
    template_folder=str(TMPL_DIR),
)

# ---------------------------------------------------------------------------
# Per-process output store (thread-safe condition-variable based)
# ---------------------------------------------------------------------------

class ProcessOutput:
    """Thread-safe append-only line buffer with Condition-based wait."""

    def __init__(self):
        self._lines: list[str] = []
        self._cond  = threading.Condition()

    def add(self, line: str) -> None:
        with self._cond:
            self._lines.append(line)
            if len(self._lines) > 500:
                self._lines = self._lines[-500:]
            self._cond.notify_all()

    def stream(self, from_idx: int = 0):
        """Iterator: yields (absolute_idx, line).  Blocks when caught up."""
        idx = from_idx
        while True:
            with self._cond:
                while idx < len(self._lines):
                    yield idx, self._lines[idx]
                    idx += 1
                # heartbeat if no new lines after 20 s
                self._cond.wait(timeout=20)
                if idx >= len(self._lines):
                    yield -1, ""   # heartbeat marker

    @property
    def current_length(self) -> int:
        with self._cond:
            return len(self._lines)


# ---------------------------------------------------------------------------
# Process manager
# ---------------------------------------------------------------------------

class ManagedProcess:
    def __init__(self, name: str):
        self.name   = name
        self.output = ProcessOutput()
        self._proc: subprocess.Popen | None = None
        self._lock  = threading.Lock()

    @property
    def is_running(self) -> bool:
        with self._lock:
            return self._proc is not None and self._proc.poll() is None

    @property
    def pid(self) -> int | None:
        with self._lock:
            return self._proc.pid if self._proc else None

    def start(self, cmd: str) -> None:
        with self._lock:
            if self._proc and self._proc.poll() is None:
                self._kill()

        self.output.add(f"▶ Starting: {cmd}")

        kwargs: dict = dict(
            shell=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            cwd=str(BASE_DIR),
            text=True,
            bufsize=1,
        )
        if IS_WINDOWS:
            kwargs["creationflags"] = subprocess.CREATE_NO_WINDOW

        proc = subprocess.Popen(cmd, **kwargs)
        with self._lock:
            self._proc = proc

        t = threading.Thread(target=self._reader, args=(proc,), daemon=True)
        t.start()

    def stop(self) -> None:
        with self._lock:
            if self._proc is None or self._proc.poll() is not None:
                return
            self._kill()
        self.output.add("■ Process stopped.")

    def _kill(self) -> None:
        """Must be called with self._lock held."""
        proc = self._proc
        if proc is None:
            return
        if IS_WINDOWS:
            try:
                subprocess.run(
                    ["taskkill", "/F", "/T", "/PID", str(proc.pid)],
                    capture_output=True,
                )
            except Exception:
                proc.terminate()
        else:
            try:
                os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
            except Exception:
                proc.terminate()

    def _reader(self, proc: subprocess.Popen) -> None:
        try:
            for line in iter(proc.stdout.readline, ""):
                self.output.add(line.rstrip())
        finally:
            try:
                proc.stdout.close()
            except Exception:
                pass
            proc.wait()
            with self._lock:
                if self._proc is proc:
                    self._proc = None
            self.output.add("✓ Process finished.")


processes: dict[str, ManagedProcess] = {
    "runner":     ManagedProcess("runner"),
    "builder":    ManagedProcess("builder"),
    "simulation": ManagedProcess("simulation"),
}

# ---------------------------------------------------------------------------
# Routes — main page
# ---------------------------------------------------------------------------

@app.route("/")
def index():
    return render_template("index.html")

# ---------------------------------------------------------------------------
# Routes — process control
# ---------------------------------------------------------------------------

@app.route("/api/process/start", methods=["POST"])
def api_start():
    data = request.get_json(force=True)
    name = data.get("process", "")
    script_path = data.get("script_path", "")
    max_time = data.get("max_time", 10)

    if name not in processes:
        return jsonify({"error": f"Unknown process: {name}"}), 400

    if name == "runner":
        cmd = "cabal run furborunner"
    elif name == "builder":
        cmd = "cabal run furbobuilder"
    elif name == "simulation":
        if not script_path:
            script_path = str(BASE_DIR / "complete.py")
        cmd = f'{sys.executable} "{script_path}" --max-time {max_time}'
    else:
        return jsonify({"error": f"Unhandled process: {name}"}), 400

    processes[name].start(cmd)
    return jsonify({"status": "started", "process": name})


@app.route("/api/process/stop", methods=["POST"])
def api_stop():
    data = request.get_json(force=True)
    name = data.get("process", "")

    if name == "all":
        # Simulation: write stop.flag first for graceful shutdown
        flag = BASE_DIR / "stop.flag"
        flag.touch()
        time.sleep(0.1)
        for ps in processes.values():
            ps.stop()
        try:
            flag.unlink(missing_ok=True)
        except Exception:
            pass
        return jsonify({"status": "all stopped"})

    if name not in processes:
        return jsonify({"error": f"Unknown process: {name}"}), 400

    if name == "simulation":
        (BASE_DIR / "stop.flag").touch()
        time.sleep(0.1)

    processes[name].stop()

    if name == "simulation":
        try:
            (BASE_DIR / "stop.flag").unlink(missing_ok=True)
        except Exception:
            pass

    return jsonify({"status": "stopped", "process": name})


@app.route("/api/process/status")
def api_status():
    return jsonify({n: {"running": ps.is_running} for n, ps in processes.items()})


# ---------------------------------------------------------------------------
# Routes — SSE streaming
# ---------------------------------------------------------------------------

@app.route("/api/stream/<name>")
def api_stream(name):
    if name not in processes:
        return jsonify({"error": "unknown process"}), 400

    ps = processes[name]
    # Support Last-Event-ID for reconnects
    try:
        start_idx = int(request.headers.get("Last-Event-ID", 0))
    except ValueError:
        start_idx = 0

    def generate():
        for idx, line in ps.output.stream(from_idx=start_idx):
            if idx == -1:          # heartbeat
                yield ": heartbeat\n\n"
            else:
                data = json.dumps(line)
                yield f"id: {idx}\ndata: {data}\n\n"

    return Response(
        generate(),
        mimetype="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
    )

# ---------------------------------------------------------------------------
# Routes — folder operations
# ---------------------------------------------------------------------------

@app.route("/api/folder/<name>")
def api_open_folder(name):
    folders = {
        "states": BASE_DIR / "FurboRunner" / "src" / "States",
        "config": BASE_DIR / "config",
    }
    if name not in folders:
        return jsonify({"error": f"Unknown folder: {name}"}), 400

    path = folders[name]
    path.mkdir(parents=True, exist_ok=True)

    try:
        if IS_WINDOWS:
            os.startfile(str(path))
        else:
            subprocess.Popen(["xdg-open", str(path)])
    except Exception as e:
        return jsonify({"error": str(e)}), 500

    return jsonify({"status": "opened", "path": str(path)})

# ---------------------------------------------------------------------------
# Routes — runtime configuration (MQTT broker, etc.)
# ---------------------------------------------------------------------------

def get_mqtt_config() -> dict:
    """Return MQTT settings from configuration.yml, overridable via env vars."""
    defaults = {"broker": "localhost", "port": 1883, "ws_port": 9001}
    if _HAVE_YAML:
        try:
            cfg_path = BASE_DIR / "config" / "configuration.yml"
            with open(cfg_path) as f:
                cfg = _yaml.safe_load(f) or {}
            mqtt = cfg.get("mqtt", {})
            defaults["broker"]  = mqtt.get("broker",  defaults["broker"])
            defaults["port"]    = int(mqtt.get("port",    defaults["port"]))
            defaults["ws_port"] = int(mqtt.get("ws_port", defaults["ws_port"]))
        except Exception:
            pass
    defaults["broker"]  = os.environ.get("MQTT_BROKER_HOST",    defaults["broker"])
    defaults["port"]    = int(os.environ.get("MQTT_BROKER_PORT",    defaults["port"]))
    defaults["ws_port"] = int(os.environ.get("MQTT_BROKER_WS_PORT", defaults["ws_port"]))
    return defaults


@app.route("/api/config")
def api_config():
    return jsonify(get_mqtt_config())


# ---------------------------------------------------------------------------
# Routes — FSM config for Mermaid diagram
# ---------------------------------------------------------------------------

@app.route("/api/fsm-config")
def api_fsm_config():
    # Prefer the JSON written by FurboBuilder (has accurate topology from the XML diagram).
    fsm_config_path = BASE_DIR / "config" / "fsm_config.json"
    if fsm_config_path.exists():
        return jsonify(json.loads(fsm_config_path.read_text()))

    states_dir = BASE_DIR / "FurboRunner" / "src" / "States"
    controllogic = BASE_DIR / "FurboRunner" / "src" / "Controllogic.hs"

    # Collect state module names (PascalCase), excluding helpers
    exclude = {"StateTemplate"}
    state_files = {
        f.stem: f
        for f in states_dir.glob("*.hs")
        if f.stem not in exclude
    }

    # ErrorState always last
    state_names = sorted(
        [s for s in state_files if s != "ErrorState"],
        key=lambda s: s.lower(),
    ) + ["ErrorState"]

    # Parse initial state from mainSF line
    initial_state = state_names[0] if state_names else "ErrorState"
    associations: list[list[str]] = []

    if controllogic.exists():
        cl_text = controllogic.read_text()
        m = re.search(r"mainSF\s*=\s*kSwitch\s+(\w+)StateSF", cl_text)
        if m:
            initial_state = m.group(1)[0].upper() + m.group(1)[1:] + "State"

    # Parse transitions from each state file:
    # look for returnA -< (..., "targetState") inside stateTransition
    for state_name, state_file in state_files.items():
        if state_name == "ErrorState":
            continue
        try:
            text = state_file.read_text()
            targets = re.findall(r'returnA\s*-<\s*\([^,\n]+,\s*"(\w+)"', text)
            for t in targets:
                pascal = t[0].upper() + t[1:]
                if pascal and pascal != "":
                    associations.append([state_name, pascal])
        except Exception:
            pass

    return jsonify({
        "states":       state_names,
        "associations": associations,
        "initialState": initial_state,
    })

# ---------------------------------------------------------------------------
# Routes — import / export project
# ---------------------------------------------------------------------------

@app.route("/api/project/import", methods=["POST"])
def api_import():
    if "file" not in request.files:
        return jsonify({"error": "No file uploaded"}), 400

    f = request.files["file"]
    if not f.filename.endswith(".zip"):
        return jsonify({"error": "File must be a .zip"}), 400

    log: list[str] = []

    with tempfile.TemporaryDirectory() as tmpdir:
        zip_path = Path(tmpdir) / "import.zip"
        f.save(str(zip_path))

        with zipfile.ZipFile(zip_path) as zf:
            zf.extractall(tmpdir)

        tmp = Path(tmpdir)

        # fsm.xml → config/
        src = tmp / "fsm.xml"
        if src.exists():
            shutil.copy2(src, BASE_DIR / "config" / "fsm.xml")
            log.append("Imported fsm.xml")
        else:
            log.append("Warning: fsm.xml not found in zip")

        # configuration.yml → config/
        src = tmp / "configuration.yml"
        if src.exists():
            shutil.copy2(src, BASE_DIR / "config" / "configuration.yml")
            log.append("Imported configuration.yml")
        else:
            log.append("Warning: configuration.yml not found in zip")

        # states/*.hs → FurboRunner/src/States/
        states_src = tmp / "states"
        states_dst = BASE_DIR / "FurboRunner" / "src" / "States"
        states_dst.mkdir(parents=True, exist_ok=True)

        if states_src.exists():
            # Remove old state files (but keep StateTemplate and ErrorState)
            keep = {"StateTemplate.hs", "ErrorState.hs"}
            for old in states_dst.glob("*.hs"):
                if old.name not in keep:
                    old.unlink()
            for hs in states_src.glob("*.hs"):
                shutil.copy2(hs, states_dst / hs.name)
                log.append(f"Imported state: {hs.name}")
        else:
            log.append("Warning: states/ folder not found in zip")

    return jsonify({"status": "ok", "log": log})


@app.route("/api/project/export", methods=["POST"])
def api_export():
    data       = request.get_json(force=True)
    proj_name  = data.get("name", "furbo_project").strip() or "furbo_project"

    buf = BytesIO()
    log: list[str] = []

    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
        # fsm.xml
        src = BASE_DIR / "config" / "fsm.xml"
        if src.exists():
            zf.write(src, "fsm.xml")
            log.append("Added fsm.xml")

        # configuration.yml
        src = BASE_DIR / "config" / "configuration.yml"
        if src.exists():
            zf.write(src, "configuration.yml")
            log.append("Added configuration.yml")

        # states/*.hs
        states_dir = BASE_DIR / "FurboRunner" / "src" / "States"
        for hs in states_dir.glob("*.hs"):
            zf.write(hs, f"states/{hs.name}")
            log.append(f"Added state: {hs.name}")

    buf.seek(0)
    return send_file(
        buf,
        mimetype="application/zip",
        as_attachment=True,
        download_name=f"{proj_name}.zip",
    )

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

if __name__ == "__main__":
    port = int(os.environ.get("FURBO_PORT", 5000))
    print(f"FurboFrontend running at http://localhost:{port}")
    print(f"Platform mode: {'Windows' if IS_WINDOWS else 'Linux'}")
    app.run(host="0.0.0.0", port=port, debug=False, threaded=True)
