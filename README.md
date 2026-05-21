# FURBO — FUnctional Reactive roBOtics

FURBO is a framework for writing Finite State Machines (FSMs) for robots in Haskell using the Yampa FRP library. A code generator (FurboBuilder) produces boilerplate from a draw.io FSM diagram and a configuration file, so you only need to fill in the state behaviour and transition logic.

---

## Repository structure

```
FURBO/
├── FurboLibrary/          # Shared Haskell library (sensor/actuator types)
├── FurboRunner/           # The FSM runtime — reads config, runs Yampa loop, talks MQTT
│   └── src/
│       ├── States/        # One .hs file per FSM state + Helper.hs
│       └── Controllers/   # Sensor/actuator data types (Turtlebot, Target, OutputState)
├── FurboBuilder/          # Code generator — produces state stubs from fsm.xml + config
│   └── templates/         # Mustache templates for generated files
├── FurboFrontend/         # Flask web app (port 5000) — live FSM view, MQTT debug panel
├── config/                # Runtime configuration (edit these per project)
│   ├── configuration.yml  # Robot/sensor parameters and state settings
│   ├── fsm.xml            # FSM diagram exported from draw.io
│   └── fsm_config.json    # Auto-generated from fsm.xml by the builder (do not edit)
├── docker/                # Docker support files
│   ├── mosquitto.conf     # MQTT broker config (TCP 1883, WebSocket 9001)
│   ├── requirements-sim.txt  # Python dependencies for complete.py and Flask
│   └── entrypoint.sh      # Container startup — auto-launches the Flask app
├── examples/              # Example projects (zip archives)
│   ├── furbo_example.zip      # Minimal: single robot, time-based Wait→Start→End FSM
│   ├── furbo_exampleTwo.zip   # Two controllers, distance-to-target transition, Helper.hs
│   └── furbo_exampleHalf.zip  # Wall-following FSM with multiple states
├── coppeliasimAssets/     # CoppeliaSim scenes — bind-mounted as a Docker volume (persists on host)
├── complete.py            # Simulation bridge: connects CoppeliaSim ↔ MQTT
├── cabal.project          # Multi-package cabal build (FurboLibrary + Runner + Builder)
├── Dockerfile             # Ubuntu 22.04 image with GHC 9.6.7, Python, CoppeliaSim
├── docker-compose.yml     # Two services: furbo-mqtt (Mosquitto) + furbo-app (custom image)
├── .dockerignore          # Limits build context to only what the Dockerfile COPYs
├── .gitignore             # Excludes build artifacts, archives, secrets, and generated files
├── xserver.ps1            # Windows: start/stop VcXsrv for X11 forwarding
├── xserver.sh             # Linux:   grant/revoke Docker X11 access via xhost
├── startcoppeliaindocker.ps1  # Windows: start/stop CoppeliaSim inside the container
└── startcoppeliaindocker.sh   # Linux:   start/stop CoppeliaSim inside the container
```

> `dist-newstyle/` is the cabal build cache — generated automatically, not committed.  
> `CoppeliaSim_Edu_*.tar.xz` must be placed in this root folder before building the Docker image (excluded from git by `.gitignore`).

---

## Quick start (Docker)

### Prerequisites

- [Docker Desktop](https://www.docker.com/products/docker-desktop/) (Windows/Mac) or Docker Engine (Linux)
- [VcXsrv](https://sourceforge.net/projects/vcxsrv/) (Windows only) for CoppeliaSim GUI
- The `CoppeliaSim_Edu_V4_*_Ubuntu22_04.tar.xz` archive placed in this folder

### 1 — Start the X server (for CoppeliaSim GUI)

**Windows:**
```powershell
powershell -ExecutionPolicy Bypass -File .\xserver.ps1 start
```

**Linux:**
```bash
./xserver.sh start
```

### 2 — Start the containers

```bash
docker compose up --build   # first time (builds the image)
docker compose up           # subsequent runs
```

The Flask frontend starts automatically and is available at **http://localhost:5000**.

### 3 — Open a shell and start CoppeliaSim (optional, needs X server)

**Windows:**
```powershell
powershell -ExecutionPolicy Bypass -File .\startcoppeliaindocker.ps1
```

**Linux:**
```bash
./startcoppeliaindocker.sh
```

Then inside the container:
```bash
coppeliaSim &
```

### 4 — Run the simulation bridge

Inside the container (or on the host with dependencies installed):
```bash
python3 complete.py
```
This connects CoppeliaSim to the MQTT broker so the runner receives sensor data.

### 5 — Shutdown

```powershell
docker compose down
powershell -ExecutionPolicy Bypass -File .\xserver.ps1 stop   # Windows
```
```bash
docker compose down
./xserver.sh stop   # Linux
```

---

## Quick start (native / without Docker)

Requirements: GHC 9.6.x, cabal, Python 3, Mosquitto, CoppeliaSim Edu.

```bash
# Build both Runner and Builder
cabal build all

# Run the Builder to generate state stubs from your FSM OR use the FurboFrontend GUI
cabal run furbobuilder

# Start the Flask frontend
cd FurboFrontend && python3 app.py

# In a separate terminal, run the simulation bridge OR use the FurboFrontend GUI
python3 complete.py

# In a separate terminal, start the runner OR use the FurboFrontend GUI
cabal run furborunner
```

---

## Typical development workflow

1. **Design your FSM** in [draw.io](https://draw.io), then export as XML and save it as `config/fsm.xml`.
2. **Edit `config/configuration.yml`** to set robot parameters, sensor names, and MQTT settings.
3. **Run FurboBuilder** (`cabal run furbobuilder`) — it generates a `.hs` stub for each state.
4. **Fill in the state logic** in `FurboRunner/src/States/<StateName>.hs`:
   - `stateBehaviour` — what the robot does in this state (motor outputs, debug message)
   - `stateTransition` — when and where to switch to another state
   - `States/Helper.hs` — shared utility functions (e.g. wheel velocity conversion), generated once and never overwritten
5. **Build and run** the runner (`cabal run furborunner`).
6. **Monitor** live FSM state, sensor values, and debug messages in the frontend at `http://localhost:5000`.

---

## Configuration files

| File | Purpose |
|------|---------|
| `config/fsm.xml` | FSM exported from draw.io — source of truth for states and transitions |
| `config/configuration.yml` | Robot/sensor parameters, MQTT broker address, state-specific settings |
| `config/fsm_config.json` | Auto-generated by FurboBuilder from `fsm.xml` — do not edit manually |

---

## MQTT topics

| Topic | Direction | Description |
|-------|-----------|-------------|
| `furbo/sensor` | Broker → Runner | Sensor data from the simulation |
| `furbo/actuator` | Runner → Broker | Motor commands |
| `furbo/debug` | Runner → Frontend | Debug strings from the active state |
| `furbo/fsm` | Runner → Frontend | Current FSM state name |

The broker listens on **TCP 1883** (runner/simulation) and **WebSocket 9001** (browser frontend).

---

## Examples

| Archive | Description |
|---------|-------------|
| `examples/furbo_example.zip` | Minimal single-robot project: Wait → Start → End |
| `examples/furbo_exampleTwo.zip` | Two controllers, distance-to-target check, Helper.hs utilities |
| `examples/furbo_exampleHalf.zip` | Wall-following: WallFollow → EnterOpening → TurnRight → ExitOpening |

Unzip an example, copy its `config/` and `FurboRunner/src/States/` contents into the project, then build and run. OR use the FurboFrontend GUI to import the examples.
