// ===============================
// FSM Messages MQTT Display
// ===============================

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

function initializeFsmMessages() {
  if (typeof mqtt === 'undefined') {
    loadScriptOnce("mqtt-script-fsm", "https://unpkg.com/mqtt/dist/mqtt.min.js", function () {
      startFsmMessagesApp();
    });
  } else {
    startFsmMessagesApp();
  }
}

function startFsmMessagesApp() {
  fetch('/api/config')
    .then(function(r) { return r.json(); })
    .catch(function() { return null; })
    .then(function(mqttCfg) {
      var brokerUrl = mqttCfg
        ? 'ws://' + mqttCfg.broker + ':' + mqttCfg.ws_port
        : 'ws://localhost:9001';
      connectMqttMessages(brokerUrl);
    });
}

function connectMqttMessages(brokerUrl) {
  const topicMessages = "furbo/output";

  var refreshRate  = 20;
  var lastMessage  = null;
  var updateTimeout = null;
  var isUpdating   = false;

  var refreshInput      = document.getElementById("refresh-rate-input");
  var messagesTextarea  = document.getElementById("fsm-messages-display");

  if (!refreshInput || !messagesTextarea) {
    console.error("[FSM-Messages] Required DOM elements not found");
    return;
  }

  var saved = localStorage.getItem('fsm-refresh-rate');
  if (saved) {
    refreshRate = parseInt(saved, 10);
    refreshInput.value = refreshRate;
  }

  var client = mqtt.connect(brokerUrl);

  client.on("connect", function () {
    console.log("[FSM-Messages] Connected to " + brokerUrl);
    client.subscribe(topicMessages, function (err) {
      if (!err) console.log("[FSM-Messages] Subscribed to " + topicMessages);
      else      console.error("[FSM-Messages] Subscribe error:", err);
    });
  });

  client.on("error", function (err) {
    console.error("[FSM-Messages] Connection error:", err);
    updateMessagesDisplay("ERROR: Failed to connect to MQTT broker at " + brokerUrl);
  });

  client.on("message", function (topic, message) {
    if (topic !== topicMessages) return;
    try {
      var raw = message.toString();
      lastMessage = {
        timestamp: new Date(),
        data: JSON.parse(raw),
        raw: raw
      };
    } catch (err) {
      lastMessage = {
        timestamp: new Date(),
        data: null,
        raw: message.toString(),
        error: err.message
      };
    }
    if (!isUpdating) scheduleUpdate();
  });

  function scheduleUpdate() {
    if (updateTimeout) clearTimeout(updateTimeout);
    isUpdating    = true;
    updateTimeout = setTimeout(function () {
      if (lastMessage) updateMessagesDisplay(formatMessage(lastMessage));
      isUpdating = false;
    }, refreshRate);
  }

  function formatMessage(obj) {
    var ts = obj.timestamp.toISOString();
    if (obj.error) {
      return "[" + ts + "] ERROR: " + obj.error + "\nRaw: " + obj.raw;
    }
    return "[" + ts + "]\n" + (obj.data
      ? JSON.stringify(obj.data, null, 2)
      : obj.raw);
  }

  function updateMessagesDisplay(content) {
    if (!messagesTextarea) return;
    messagesTextarea.value     = content;
    messagesTextarea.scrollTop = 0;
  }

  refreshInput.addEventListener('input', function () {
    var v = parseInt(this.value, 10);
    if (!isNaN(v) && v > 0) {
      refreshRate = v;
      localStorage.setItem('fsm-refresh-rate', v.toString());
    }
  });

  refreshInput.addEventListener('blur', function () {
    var v = parseInt(this.value, 10);
    if (isNaN(v) || v <= 0) this.value = refreshRate;
  });

  console.log("[FSM-Messages] App started, broker: " + brokerUrl);
}

// Auto-init
if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initializeFsmMessages);
} else {
  initializeFsmMessages();
}
