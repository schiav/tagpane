// Receiver entry point (plan §2.4): wires connection.js (state machine), storage.js, media.js and ui.js,
// owns the WebSocket and performs the effects the model asks for. ES5, no modules, no inline script.
// Load order (index.html): protocol, storage, connection, media, i18n, ui, touch, main (i18n before ui).
(function () {
  'use strict';

  var IMM = window.IMM;
  var protocol = IMM.protocol;
  var conn = IMM.connection;
  var store = IMM.storage.browser(window, document);
  IMM.i18n.applyStatic(document); // static texts, <html lang>, Home Screen title
  var ui = IMM.ui.create(document);
  var VERSION = protocol.VERSION;

  var RELOAD_GUARD_KEY = 'imm.reloaded';
  var PAIRED_HOLD_MS = 1500; // shows "Paired" before going on with the connection

  var ws = null;
  var sessionId = null;
  var paired = false;
  var inputOn = false; // off until the Mac says otherwise, so touches are not captured for nothing

  // Connection: the model comes from connection.js; here we only perform the effects.
  var model = conn.initial();
  var retryTimer = null;
  var holdTimer = null;
  var tickTimer = null;
  var stableTimer = null; // 10 s in STREAMING reset the backoff (connection.js, event stable)
  var pendingPin = '';
  var pendingCredential = null; // only between the credential message and the save-credential effect

  var media = IMM.media.create({
    ui: ui,
    send: send,
    dispatch: dispatch,
    sessionId: function () { return paired ? sessionId : null; }
  });

  function send(obj) {
    if (ws && ws.readyState === 1) { ws.send(JSON.stringify(obj)); }
  }

  function render() {
    ui.render(model, conn.describe(model));
  }

  function clearTimers() {
    if (retryTimer !== null) { window.clearTimeout(retryTimer); retryTimer = null; }
    if (tickTimer !== null) { window.clearInterval(tickTimer); tickTimer = null; }
  }

  // Closes the socket without firing `socket-closed` (we decided the close).
  function closeSocket() {
    if (holdTimer !== null) { window.clearTimeout(holdTimer); holdTimer = null; }
    ui.showPaired(null);
    var old = ws;
    ws = null;
    sessionId = null;
    paired = false;
    inputOn = false;
    media.teardown();
    if (old) {
      old.onopen = null; old.onmessage = null; old.onclose = null; old.onerror = null;
      try { old.close(1000); } catch (e) { /* already closed */ }
    }
  }

  function scheduleRetry(ms) {
    clearTimers();
    retryTimer = window.setTimeout(function () { retryTimer = null; dispatch({ type: 'retry-timer' }); }, ms);
    // Updates the countdown on screen.
    var left = ms;
    tickTimer = window.setInterval(function () {
      left -= 1000;
      if (left <= 0) { window.clearInterval(tickTimer); tickTimer = null; return; }
      model.retryInMs = left;
      render();
    }, 1000);
  }

  function sendReady() {
    if (holdTimer !== null) { window.clearTimeout(holdTimer); holdTimer = null; }
    ui.showPaired(null);
    if (ws && paired && sessionId) { send({ v: VERSION, type: 'receiver-ready', sessionId: sessionId }); }
  }

  // End of the ~1.5 s of "Paired". The warnings (limit reached, credential not stored) wait for Continue instead.
  function onHoldDone() {
    holdTimer = null;
    if (ui.pairedSticky()) { return; }
    sendReady();
  }

  function openSocket(mode) {
    var caps = protocol.detect();
    var pin = pendingPin;
    pendingPin = '';
    var sock = new window.WebSocket('wss://' + window.location.host + '/signal');
    ws = sock;
    sock.onopen = function () {
      if (ws !== sock) { return; }
      if (mode === 'resume') {
        // The token only leaves here, in the `resume` message.
        var cred = store.load();
        if (!cred) { dispatch({ type: 'server-error', code: 'DEVICE_UNKNOWN' }); return; }
        send({ v: VERSION, type: 'resume', deviceId: cred.deviceId, token: cred.token, capabilities: caps });
      } else {
        send({ v: VERSION, type: 'pair-request', pin: pin, capabilities: caps, remember: true });
      }
      pin = '';
    };
    sock.onmessage = function (ev) { if (ws === sock) { onMessage(ev); } };
    sock.onclose = function () { if (ws === sock) { ws = null; sessionId = null; paired = false; inputOn = false; media.teardown(); dispatch({ type: 'socket-closed' }); } };
    sock.onerror = function () { /* onclose reports it */ };
  }

  // Loop guard: sessionStorage survives the tab reload; if it can't be written, we don't reload.
  function reloadGuardSet() {
    try { return window.sessionStorage.getItem(RELOAD_GUARD_KEY) !== null; } catch (e) { return true; }
  }
  function clearReloadGuard() {
    try { window.sessionStorage.removeItem(RELOAD_GUARD_KEY); } catch (e) { /* no sessionStorage */ }
  }
  function onReceiverOutdated() {
    if (!reloadGuardSet()) {
      try {
        window.sessionStorage.setItem(RELOAD_GUARD_KEY, '1');
        ui.setStatus(IMM.i18n.t('status.updating'));
        window.location.reload();
        return;
      } catch (e) { /* nowhere to store the guard: falls back to the manual instruction */ }
    }
    ui.setStatus(IMM.i18n.t('lead.outdated'));
  }

  function perform(effect) {
    switch (effect.type) {
      case 'receiver-outdated': onReceiverOutdated(); break;
      case 'connect': openSocket(effect.mode); break;
      case 'close': closeSocket(); break;
      case 'send-stop':
        if (ws && paired && sessionId) { send({ v: VERSION, type: 'stop', sessionId: sessionId, reason: 'USER_STOP' }); }
        break;
      case 'schedule-retry': scheduleRetry(effect.ms); break;
      case 'cancel-retry': clearTimers(); break;
      case 'clear-credential': store.clear(); break;
      case 'save-credential':
        // Saves and confirms BEFORE saying "Paired" (a forced close right after writing can lose the data).
        var cred = pendingCredential;
        pendingCredential = null;
        if (!(cred && store.save(cred))) {
          model.hasCredential = false;
          if (model.mode === 'pair') { ui.showPaired('savefail'); }
        }
        cred = null;
        break;
    }
  }

  function syncStableTimer() {
    if (model.state !== 'STREAMING' || model.attempt === 0) {
      if (stableTimer !== null) { window.clearTimeout(stableTimer); stableTimer = null; }
    } else if (stableTimer === null) {
      stableTimer = window.setTimeout(function () { stableTimer = null; dispatch({ type: 'stable' }); }, conn.STABLE_MS);
    }
  }

  function dispatch(event) {
    var r = conn.reduce(model, event);
    var i;
    model = r.model;
    for (i = 0; i < r.effects.length; i++) { perform(r.effects[i]); }
    syncStableTimer();
    render();
  }

  function onMessage(ev) {
    var m = protocol.parseServerMessage(ev.data);
    if (!m) { return; }
    var event = conn.eventFor(m);
    // It got to talk to the host without being refused as outdated: allows a future reload.
    if (m.type === 'paired' || m.type === 'pair-pending') { clearReloadGuard(); }
    if (m.type === 'paired') {
      if (typeof m.sessionId !== 'string' || !protocol.SID_RE.test(m.sessionId)) { return; }
      sessionId = m.sessionId;
      paired = true;
      dispatch(event);
      if (model.mode === 'pair') {
        // 1st pairing: holds receiver-ready ~1.5 s so "Paired" shows (the credential arrives right after).
        ui.showPaired(model.rememberLimit ? 'limit' : 'ok');
        holdTimer = window.setTimeout(onHoldDone, PAIRED_HOLD_MS);
      } else {
        sendReady();
      }
    } else if (m.type === 'credential') {
      pendingCredential = { deviceId: m.deviceId, token: m.token };
      dispatch(event);
      pendingCredential = null;
    } else if (m.type === 'offer') {
      media.onOffer(m);
    } else if (m.type === 'input-state') {
      inputOn = m.enabled === true;
    } else if (m.type === 'stop') {
      if (!paired || m.sessionId !== sessionId) { return; }
      dispatch(event);
    } else if (event) {
      dispatch(event);
    }
  }

  function onConnectClick() {
    var st = model.state;
    if (st === 'PAIR') {
      if (ui.ackRevoked()) { return; }
      var caps = protocol.detect();
      var missing = protocol.missingFeatures(caps);
      if (missing.length > 0) { ui.showIncompatible(caps); return; }
      var pin = ui.pinValue();
      if (!protocol.PIN_RE.test(pin)) { ui.setStatus(IMM.i18n.t('status.pinInvalid')); return; }
      pendingPin = pin;
      ui.clearPin();
      dispatch({ type: 'pair-submit' });
    } else if (st === 'RETRY' || st === 'BUSY') {
      dispatch({ type: 'retry-now' });
    } else if (st === 'PAUSED') {
      dispatch({ type: 'user-connect' });
    }
  }

  function disconnect() { dispatch({ type: 'user-disconnect' }); }

  // Hiding/locking Safari: tells the Mac and stops the local peer (connection.js: HIDDEN, no backoff).
  // Becoming visible again reconnects right away.
  function onVisibility() {
    dispatch({ type: document.hidden ? 'hidden' : 'visible' });
  }

  ui.onConnect(onConnectClick);
  ui.onDisconnect(disconnect);
  ui.onContinue(function () { if (model.state === 'CONNECTING') { sendReady(); } });
  if (typeof window.addEventListener === 'function') { window.addEventListener('pagehide', function () { dispatch({ type: 'hidden' }); }); }
  if (typeof document.addEventListener === 'function') { document.addEventListener('visibilitychange', onVisibility); }
  IMM.ui.trackKeyboard(document);
  if (IMM.touch && ui.video) {
    IMM.touch.attach({
      video: ui.video,
      enabled: function () { return inputOn && paired && model.state === 'STREAMING'; },
      overlayVisible: ui.overlayVisible,
      diagVisible: ui.diagVisible,
      toggleOverlay: ui.toggleOverlay,
      send: function (e) {
        send({ v: VERSION, type: 'input', sessionId: sessionId, kind: e.kind, x: e.x, y: e.y, dx: e.dx, dy: e.dy });
      }
    });
  }
  ui.showPlay(false);
  ui.renderDiag(protocol.detect());
  (function boot() {
    var caps = protocol.detect();
    var missing = protocol.missingFeatures(caps);
    if (missing.length > 0) {
      ui.showIncompatible(caps);
      ui.disableConnect();
      return;
    }
    dispatch({ type: 'start', hasCredential: store.load() !== null });
  }());
})();
