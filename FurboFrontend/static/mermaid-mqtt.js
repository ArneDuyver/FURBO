// ===============================
// Mermaid + MQTT State Diagram
// ===============================

function ensureMermaidContainer() {
  if (!document.getElementById("mermaid-container")) {
    var div = document.createElement("div");
    div.id = "mermaid-container";
    div.className = "fade-in";
    div.textContent = "Loading...";
    document.body.appendChild(div);
  }
}

function loadScriptOnce(id, src, callback) {
  if (document.getElementById(id)) {
    if (callback) callback();
    return;
  }
  var script = document.createElement("script");
  script.src = src;
  script.id  = id;
  if (callback) script.onload = callback;
  document.head.appendChild(script);
}

function loadMermaidApp() {
  mermaid.initialize({ startOnLoad: false });
  ensureMermaidContainer();
  Promise.all([
    fetch('/api/fsm-config').then(function(r) { return r.json(); }).catch(function() { return null; }),
    fetch('/api/config').then(function(r) { return r.json(); }).catch(function() { return null; })
  ]).then(function(results) {
    var cfg = results[0] || {
      states: ['StartState', 'EndState', 'ErrorState'],
      associations: [['StartState', 'EndState']],
      initialState: 'StartState'
    };
    var mqttCfg = results[1];
    var brokerUrl = mqttCfg
      ? 'ws://' + mqttCfg.broker + ':' + mqttCfg.ws_port
      : 'ws://localhost:9001';
    startApp(cfg, brokerUrl);
  });
}

// Load Mermaid, then MQTT, then run app
loadScriptOnce(
  "mermaid-script",
  "https://cdn.jsdelivr.net/npm/mermaid@10/dist/mermaid.min.js",
  function () {
    loadScriptOnce("mqtt-script", "https://unpkg.com/mqtt/dist/mqtt.min.js", function () {
      loadMermaidApp();
    });
  }
);

if (!document.getElementById("mermaid-css")) {
  var link = document.createElement("link");
  link.rel  = "stylesheet";
  link.href = "https://cdn.jsdelivr.net/npm/mermaid@10/dist/mermaid.min.css";
  link.id   = "mermaid-css";
  document.head.appendChild(link);
}

if (!document.getElementById("mermaid-style")) {
  var style = document.createElement("style");
  style.id  = "mermaid-style";
  style.textContent = `
    #mermaid-container {
      transition: opacity 0.5s ease;
      opacity: 1;
      min-height: 200px;
    }
    #mermaid-container.fade-in  { opacity: 1; }
    #mermaid-container:not(.fade-in) { opacity: 0; }

    .mermaid .highlight > rect {
      fill: #ffeb3b !important;
      stroke: #f57f17 !important;
      stroke-width: 3px;
    }
    .mermaid .errorState > rect {
      fill: #ffebee !important;
      stroke: #c62828 !important;
      stroke-width: 2px !important;
    }
    .mermaid .error > rect {
      fill: #ffcdd2 !important;
      stroke: #d32f2f !important;
      stroke-width: 3px !important;
    }
  `;
  document.head.appendChild(style);
}

// ===============================
// Main App Logic
// ===============================

function startApp(config, brokerUrl) {
  const topicHighlight = "furbo/output";

  var diagramData = {
    classes:      config.states      || ['StartState', 'EndState', 'ErrorState'],
    associations: config.associations || [],
  };
  var activeClass = config.initialState || diagramData.classes[0] || 'StartState';

  var client = mqtt.connect(brokerUrl);

  client.on("connect", function () {
    console.log("[Mermaid] Connected to MQTT at " + brokerUrl);
    client.subscribe(topicHighlight, function (err) {
      if (!err) console.log("[Mermaid] Subscribed to " + topicHighlight);
    });
  });

  client.on("message", function (topic, message) {
    try {
      var data = JSON.parse(message.toString());
      if (topic === topicHighlight) {
        var newState = data.outputData && data.outputData.state
          ? data.outputData.state
          : null;

        var stateChanged = false;

        if (newState && diagramData.classes.indexOf(newState) !== -1) {
          if (activeClass !== newState) {
            activeClass  = newState;
            stateChanged = true;
          }
        } else if (newState) {
          console.log("[Mermaid] Unknown state received:", newState);
          if (activeClass !== "ErrorState") {
            activeClass  = "ErrorState";
            stateChanged = true;
          }
        }

        if (stateChanged) updateDiagram();
      }
    } catch (err) {
      console.error("[Mermaid] Parse error:", err);
      if (activeClass !== "ErrorState") {
        activeClass = "ErrorState";
        updateDiagram();
      }
    }
  });

  function updateDiagram() {
    var container = document.getElementById("mermaid-container");
    if (!container) return;

    var diagram = "graph LR\n";
    diagramData.classes.forEach(function (cls) {
      var isError = cls === "ErrorState" || cls === "Error";
      if (cls === activeClass) {
        if (isError) {
          diagram += cls + '(["' + cls + '"]):::error\n';
        } else {
          diagram += cls + '(["' + cls + '"]):::highlight\n';
        }
      } else {
        if (isError) {
          diagram += cls + "([" + cls + "]):::errorState\n";
        } else {
          diagram += cls + "(" + cls + ")\n";
        }
      }
    });
    diagramData.associations.forEach(function (pair) {
      diagram += pair[0] + " --> " + pair[1] + "\n";
    });

    container.classList.remove("fade-in");
    container.innerHTML = '<pre class="mermaid">' + diagram + '</pre>';
    mermaid.init(undefined, container.querySelector(".mermaid"));
    setTimeout(function () { container.classList.add("fade-in"); }, 10);
  }

  updateDiagram();
}
