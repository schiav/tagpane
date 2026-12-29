// Integration test for the receiver wiring (js/main.js with protocol, storage, connection, media and ui) against a fake DOM/WebSocket/timers.
// ES5 only. Loads the real sources; nothing here touches a network or a real storage.
var ID = '0123456789abcdef0123456789abcdef';
var TOKEN = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopq';
var SID = 'fedcba9876543210fedcba9876543210';

function el() {
  return { textContent: '', value: '', disabled: false, hidden: false, className: '', listeners: {},
    addEventListener: function (n, f) { this.listeners[n] = f; }, setAttribute: function () {}, focused: 0, focus: function () { this.focused++; },
    click: function () { this.listeners.click(); } };
}

// Builds a fresh world. `opts.local` / `opts.cookie` seed the stores.
function world(opts) {
  opts = opts || {};
  var w = { els: {}, sockets: [], timers: [], now: 0, local: opts.local || {}, jar: opts.jar || '', docListeners: {} };
  ['pin-input', 'connect-btn', 'disconnect-btn', 'status', 'diag', 'video', 'play-btn', 'rx-stats', 'pin-label', 'screen-cap', 'screen-title', 'dots', 'device-name', 'mac-name', 'device-field', 'attempt-field', 'attempt-value', 'last-field', 'last-value', 'checks', 'diag-block', 'overlay', 'ov-rate', 'ov-meta', 'ov-diag-btn', 'ov-disc-btn', 'diag-open', 'diag-back-btn', 'continue-btn', 'next-field', 'next-value', 'dg-receiver', 'dg-mac', 'dg-video', 'dg-rate', 'dg-ice', 'dg-loss', 'dg-error', 'dg-session'].forEach(function (id) { w.els[id] = el(); });
  window.IMM = {};
  window.navigator = { userAgent: 'TestUA', language: opts.lang || 'pt-BR' }; // pt-BR: the assertions read the pt-BR texts
  window.isSecureContext = true;
  window.Promise = Promise;
  window.MediaStream = function () {};
  window.HTMLVideoElement = function () {}; window.HTMLVideoElement.prototype = { srcObject: null };
  window.RTCPeerConnection = function () {}; window.RTCPeerConnection.prototype.getStats = function () {};
  w.session = opts.session || {}; w.reloads = 0;
  window.location = { host: 'example-mac.local:8443', reload: function () { w.reloads++; } };
  window.sessionStorage = opts.noSession ? { getItem: function () { throw new Error('denied'); }, setItem: function () { throw new Error('denied'); }, removeItem: function () { throw new Error('denied'); } } : {
    getItem: function (k) { return Object.prototype.hasOwnProperty.call(w.session, k) ? w.session[k] : null; },
    setItem: function (k, v) { w.session[k] = String(v); },
    removeItem: function (k) { delete w.session[k]; }
  };
  window.localStorage = {
    getItem: function (k) { return Object.prototype.hasOwnProperty.call(w.local, k) ? w.local[k] : null; },
    setItem: function (k, v) { w.local[k] = String(v); },
    removeItem: function (k) { delete w.local[k]; }
  };
  w.cookieWrites = [];
  window.document = {
    body: { className: '' }, hidden: false,
    getElementById: function (id) { return w.els[id]; },
    addEventListener: function (n, f) { w.docListeners[n] = f; }
  };
  Object.defineProperty(window.document, 'cookie', {
    configurable: true,
    get: function () { return w.jar; },
    set: function (v) {
      w.cookieWrites.push(v);
      var kv = v.split(';')[0], name = kv.split('=')[0], val = kv.slice(name.length + 1);
      w.jar = /Max-Age=0/.test(v) ? '' : name + '=' + val;
    }
  });
  window.setTimeout = function (f, ms) { w.timers.push({ f: f, at: w.now + ms, id: w.timers.length + 1, on: true, every: 0 }); return w.timers.length; };
  window.setInterval = function (f, ms) { w.timers.push({ f: f, at: w.now + ms, id: w.timers.length + 1, on: true, every: ms }); return w.timers.length; };
  window.clearTimeout = window.clearInterval = function (id) { if (id && w.timers[id - 1]) { w.timers[id - 1].on = false; } };
  window.addEventListener = function () {};
  window.WebSocket = function (url) {
    this.url = url; this.sent = []; this.closed = false; w.sockets.push(this);
  };
  window.WebSocket.prototype.send = function (d) { this.sent.push(JSON.parse(d)); };
  window.WebSocket.prototype.close = function () { this.closed = true; };
  Object.defineProperty(window.WebSocket.prototype, 'readyState', { get: function () { return this.closed ? 3 : 1; } });
  w.advance = function (ms) {
    var end = w.now + ms, i, t, fired;
    do {
      fired = false;
      for (i = 0; i < w.timers.length; i++) {
        t = w.timers[i];
        if (t.on && t.at <= end) {
          w.now = Math.max(w.now, t.at);
          if (t.every) { t.at += t.every; } else { t.on = false; }
          t.f(); fired = true;
        }
      }
    } while (fired);
    w.now = end;
  };
  w.boot = function () {
    ['protocol', 'storage', 'connection', 'media', 'i18n', 'ui', 'touch', 'main'].forEach(function (n) { load('Resources/receiver/js/' + n + '.js'); });
  };
  w.status = function () { return w.els.status.textContent; };
  w.server = function (obj) { obj.v = 1; var s = w.sockets[w.sockets.length - 1]; s.onmessage({ data: JSON.stringify(obj) }); };
  w.open = function () { w.sockets[w.sockets.length - 1].onopen(); };
  w.lastSent = function () { var s = w.sockets[w.sockets.length - 1]; return s.sent[s.sent.length - 1]; };
  return w;
}
function stored() { return { 'imm.credential': JSON.stringify({ deviceId: ID, token: TOKEN }) }; }

test('boot without credential -> Parear screen, no socket', function () {
  var w = world(); w.boot();
  eq(w.sockets.length, 0);
  eq(w.els['connect-btn'].textContent, 'Parear');
  eq(w.els['pin-input'].hidden, false);
  ok(/\bs-pair\b/.test(window.document.body.className), window.document.body.className);
  eq(w.els['screen-title'].textContent, 'Parear este iPad');
  eq(w.els['device-name'].textContent, 'Este aparelho');
  eq(w.els['mac-name'].textContent, 'example-mac.local:8443');
});

test('pair -> approval screen class and title follow the state', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456';
  w.els['connect-btn'].click(); w.open();
  w.server({ type: 'pair-pending' });
  ok(/\bs-approve\b/.test(window.document.body.className), window.document.body.className);
  eq(w.els['screen-title'].textContent, 'Aprove no Mac');
});

test('boot with stored credential connects by itself and sends resume with the token, no pin', function () {
  var w = world({ local: stored() }); w.boot();
  eq(w.sockets.length, 1);
  eq(w.sockets[0].url, 'wss://example-mac.local:8443/signal');
  w.open();
  var m = w.lastSent();
  eq(m.type, 'resume'); eq(m.deviceId, ID); eq(m.token, TOKEN); eq(m.v, 1);
  ok(m.capabilities && typeof m.capabilities === 'object');
  eq(w.els['pin-input'].hidden, true);
});

test('boot ignores and expires a legacy cookie: no restore from it, back to Parear', function () {
  var w = world({ jar: 'imm_cred=' + ID + '.' + TOKEN }); w.boot();
  eq(w.sockets.length, 0, 'cookie is not a credential');
  eq(w.local['imm.credential'], undefined);
  eq(w.els['connect-btn'].textContent, 'Parear');
  eq(w.jar, '', 'legacy cookie expired');
  ok(/^imm_cred=; Max-Age=0.*Path=\/; Secure; SameSite=Strict$/.test(w.cookieWrites[0]), w.cookieWrites[0]);
});

test('only the resume message carries the token', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  eq(JSON.stringify(w.sockets[0].sent).split(TOKEN).length - 1, 1);
});

test('pairing sends pair-request with remember:true; credential is saved before "Pareado" and ready is held ~1.5 s', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456';
  w.els['connect-btn'].click();
  eq(w.sockets.length, 1);
  w.open();
  var req = w.lastSent();
  eq(req.type, 'pair-request'); eq(req.pin, '123456'); eq(req.remember, true);
  eq(w.els['pin-input'].value, '');
  w.server({ type: 'pair-pending' });
  eq(w.status(), 'Clique em Aprovar no menu do Tagpane, na barra de menus do Mac.');
  w.server({ type: 'paired', sessionId: SID });
  w.server({ type: 'credential', deviceId: ID, token: TOKEN });
  ok(w.local['imm.credential'] !== undefined, 'localStorage written');
  var i;
  for (i = 0; i < w.cookieWrites.length; i++) { ok(w.cookieWrites[i].indexOf(TOKEN) < 0, 'no token in any cookie write'); }
  eq(w.els['screen-title'].textContent, 'Pareado'); ok(/^s-paired\b/.test(window.document.body.className), window.document.body.className);
  ok(w.status().indexOf('conecta sozinho') >= 0, w.status());
  eq(w.els['next-field'].hidden, false); eq(w.els['next-value'].textContent, 'Conectando…'); eq(w.els['continue-btn'].hidden, true);
  eq(w.sockets[0].sent.length, 1, 'receiver-ready is held');
  w.advance(1400);
  eq(w.sockets[0].sent.length, 1);
  w.advance(200);
  eq(w.lastSent(), { v: 1, type: 'receiver-ready', sessionId: SID });
  eq(w.els['screen-title'].textContent, 'Conectando ao Mac…', 'Pareado gives way to Conectando');
});

test('F-RM5 I2: if the credential cannot be stored the user is told and the screen waits for Continuar', function () {
  var w = world(); w.boot();
  window.localStorage.setItem = function () { throw new Error('quota'); };
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'paired', sessionId: SID });
  w.server({ type: 'credential', deviceId: ID, token: TOKEN });
  ok(w.status().indexOf('não foi possível guardar') >= 0, w.status());
  eq(w.els['screen-title'].textContent, 'Pareado'); eq(w.els['continue-btn'].hidden, false); eq(w.els.status.className, 'lead err');
  w.advance(10000);
  eq(w.sockets[0].sent.length, 1, 'receiver-ready waits for Continuar');
  w.els['continue-btn'].click();
  eq(w.lastSent(), { v: 1, type: 'receiver-ready', sessionId: SID });
  eq(w.els['screen-title'].textContent, 'Conectando ao Mac…');
  eq(w.els['continue-btn'].hidden, true);
});

test('F-RM5 I2: the device limit shows its own Pareado variant until Continuar', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'paired', sessionId: SID, rememberLimit: true });
  w.server({ type: 'credential', deviceId: ID, token: TOKEN });
  ok(w.status().indexOf('não será lembrado: limite de aparelhos') >= 0, w.status());
  eq(w.els['continue-btn'].hidden, false);
  w.advance(5000);
  eq(w.sockets[0].sent.length, 1);
  w.els['continue-btn'].click();
  eq(w.lastSent().type, 'receiver-ready');
});

test('F-RM5 I2: the Pareado screen is cleared when the socket drops', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'paired', sessionId: SID });
  w.sockets[0].onclose();
  ok(w.els['screen-title'].textContent !== 'Pareado');
});

test('F-RM5 I1: BUSY while pairing returns to Parear with the BUSY text and opens no new socket', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'error', code: 'BUSY', message: 'x' });
  eq(w.status(), 'Outro aparelho está usando o Tagpane. Tente de novo quando ele desconectar.');
  eq(w.els['pin-input'].hidden, false);
  w.advance(60000);
  eq(w.sockets.length, 1);
});

test('F-RM5 M1/M3/M4: texts of the code form', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'error', code: 'AUTH_FAILED', message: 'x' });
  eq(w.status(), 'Código incorreto ou expirado. Tente de novo.');
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'error', code: 'PERMISSION_REQUIRED', message: 'x' });
  eq(w.status(), 'Erro no Mac (PERMISSION_REQUIRED). Veja o menu do Tagpane.');
  ok(/pin-error/.test(window.document.body.className));
});

test('F-RM5 M1: after Parear de novo the code field is not born in the error state', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  w.server({ type: 'error', code: 'DEVICE_REVOKED', message: 'x' });
  w.els['connect-btn'].click();
  ok(!/pin-error/.test(window.document.body.className), window.document.body.className);
  ok(w.status().indexOf('Digite o código de 6 dígitos') === 0, w.status());
  eq(w.els.status.className, 'lead');
});

test('F-RM5 M2: the overlay does not hide while one of its buttons has focus', function () {
  var w = playingWorld();
  w.els.video.listeners.click();
  window.document.activeElement = w.els['ov-disc-btn'];
  w.advance(9000);
  eq(w.els.overlay.hidden, false);
  window.document.activeElement = null;
  w.advance(3100);
  eq(w.els.overlay.hidden, true);
});

test('invalid PIN does not open a socket', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '12ab'; w.els['connect-btn'].click();
  eq(w.sockets.length, 0);
});

test('DEVICE_REVOKED on resume erases the credential and the legacy cookie and returns to Parear', function () {
  var w = world({ local: stored(), jar: 'imm_cred=' + ID + '.' + TOKEN }); w.boot(); w.open();
  w.server({ type: 'error', code: 'DEVICE_REVOKED', message: 'x' });
  eq(w.local['imm.credential'], undefined);
  eq(w.jar, '');
  // P42: a dedicated screen first; "Parear de novo" then shows the code form
  eq(w.els['connect-btn'].textContent, 'Parear de novo');
  eq(w.els['pin-input'].hidden, true);
  eq(w.els['screen-title'].textContent, 'Este iPad foi esquecido');
  ok(/\bs-revoked\b/.test(window.document.body.className), window.document.body.className);
  w.els['connect-btn'].click();
  eq(w.sockets.length, 1, 'tapping Parear de novo opens no socket');
  eq(w.els['connect-btn'].textContent, 'Parear');
  eq(w.els['pin-input'].hidden, false);
  ok(/\bs-pair\b/.test(window.document.body.className), window.document.body.className);
  w.advance(60000);
  eq(w.sockets.length, 1, 'no automatic reconnect');
});

test('DEVICE_UNKNOWN also erases both copies', function () {
  var w = world({ local: stored(), jar: 'imm_cred=' + ID + '.' + TOKEN }); w.boot(); w.open();
  w.server({ type: 'error', code: 'DEVICE_UNKNOWN', message: 'x' });
  eq(w.local['imm.credential'], undefined); eq(w.jar, '');
});

test('socket drop retries with backoff 1 s then 2 s and resumes again', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  w.sockets[0].onclose();
  eq(w.els['attempt-value'].textContent, '1 · próxima em 1 s');
  eq(w.els['screen-title'].textContent, 'O Mac não respondeu');
  w.advance(900); eq(w.sockets.length, 1);
  w.advance(200); eq(w.sockets.length, 2);
  w.open(); eq(w.lastSent().type, 'resume');
  w.sockets[1].onclose();
  w.advance(1900); eq(w.sockets.length, 2);
  w.advance(200); eq(w.sockets.length, 3);
});

test('BUSY shows the busy message and retries in 30 s', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  w.server({ type: 'error', code: 'BUSY', message: 'x' });
  ok(w.status().indexOf('Outro aparelho') >= 0);
  w.advance(29000); eq(w.sockets.length, 1);
  w.advance(1500); eq(w.sockets.length, 2);
});

test('REPLACED pauses without reconnecting; Conectar resumes', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  w.server({ type: 'paired', sessionId: SID });
  w.server({ type: 'stop', sessionId: SID, reason: 'REPLACED' });
  w.advance(120000);
  eq(w.sockets.length, 1);
  eq(w.els['connect-btn'].textContent, 'Conectar');
  w.els['connect-btn'].click();
  eq(w.sockets.length, 2);
});

test('hidden stops without retrying; visible reconnects at once', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  w.server({ type: 'paired', sessionId: SID });
  window.document.hidden = true; w.docListeners.visibilitychange();
  eq(w.sockets[0].sent[w.sockets[0].sent.length - 1].type, 'stop');
  w.advance(60000); eq(w.sockets.length, 1);
  window.document.hidden = false; w.docListeners.visibilitychange();
  eq(w.sockets.length, 2);
});

test('token never appears in the status text or diagnostics', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'paired', sessionId: SID });
  w.server({ type: 'credential', deviceId: ID, token: TOKEN });
  ok(w.status().indexOf(TOKEN) < 0); ok(w.els.diag.textContent.indexOf(TOKEN) < 0);
});

test('F-RM4 D1: dropped socket while pairing goes back to Parear with a clear message and opens no new socket', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.sockets[0].onclose();
  w.advance(60000);
  eq(w.sockets.length, 1, 'no reconnect with an empty PIN');
  ok(w.status().indexOf('código') >= 0 && w.status().indexOf('Conexão perdida') >= 0, w.status());
  eq(w.els['pin-input'].hidden, false);
});

test('F-RM4 M2: Desconectar is enabled while waiting for approval and cancels the wait', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'pair-pending' });
  eq(w.els['disconnect-btn'].disabled, false);
  w.els['disconnect-btn'].click();
  ok(w.sockets[0].closed, 'socket closed');
  ok(w.status().indexOf('encerrada') >= 0, w.status());
  eq(w.els['screen-title'].textContent, 'Desconectado');
});

test('F-RM4 S2: paired with rememberLimit tells the user this iPad will not be remembered', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  w.server({ type: 'paired', sessionId: SID, rememberLimit: true });
  eq(w.status().indexOf('Este iPad não será lembrado: limite de aparelhos.'), 0);
  w.advance(1600);
  eq(w.status().indexOf('Este iPad não será lembrado: limite de aparelhos.'), 0, 'stays until Continuar');
});

// ---- P32: receptor desatualizado ----
test('capabilities carry receiverVersion in pair-request and resume (valid, <= 64 chars)', function () {
  var w = world(); w.boot();
  w.els['pin-input'].value = '123456'; w.els['connect-btn'].click(); w.open();
  var v = w.lastSent().capabilities.receiverVersion;
  ok(typeof v === 'string' && /^[A-Za-z0-9._-]{1,64}$/.test(v), 'pair-request version: ' + v);
  var w2 = world({ local: stored() }); w2.boot(); w2.open();
  eq(w2.lastSent().capabilities.receiverVersion, v);
});

test('RECEIVER_OUTDATED reloads once, with a sessionStorage guard', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  w.server({ type: 'error', code: 'RECEIVER_OUTDATED', message: 'x' });
  eq(w.reloads, 1);
  ok(w.session['imm.reloaded'] !== undefined, 'guard set');
  eq(w.sockets[0].closed, true);
});

test('still outdated after the reload: no loop, shows the manual instruction', function () {
  var w = world({ local: stored(), session: { 'imm.reloaded': '1' } }); w.boot(); w.open();
  w.server({ type: 'error', code: 'RECEIVER_OUTDATED', message: 'x' });
  eq(w.reloads, 0);
  eq(w.status(), 'Atualize: feche e abra o Tagpane');
  w.advance(60000);
  eq(w.sockets.length, 1, 'no automatic reconnect');
  eq(w.reloads, 0);
});

test('guard is cleared after a good connection, so a later update can reload again', function () {
  var w = world({ local: stored(), session: { 'imm.reloaded': '1' } }); w.boot(); w.open();
  w.server({ type: 'paired', sessionId: SID });
  eq(w.session['imm.reloaded'], undefined);
});

test('sessionStorage unavailable: never reloads (cannot guard against a loop), shows the instruction', function () {
  var w = world({ local: stored(), noSession: true }); w.boot(); w.open();
  w.server({ type: 'error', code: 'RECEIVER_OUTDATED', message: 'x' });
  eq(w.reloads, 0);
  eq(w.status(), 'Atualize: feche e abra o Tagpane');
});

// ---- P42: streaming overlay, errors, Pausado, Toque para começar, Diagnóstico ----
// A fake peer that records its listeners: enough for media.js up to `track` and `playing`.
function fakePeers(peers) {
  peers = peers || [];
  window.RTCPeerConnection = function () {
    var self = this;
    this.listeners = {}; this.iceGatheringState = 'new'; this.iceConnectionState = 'new'; peers.push(this);
    this.fire = function (n, ev) { if (self.listeners[n]) { self.listeners[n](ev); } };
  };
  window.RTCPeerConnection.prototype.addEventListener = function (n, f) { this.listeners[n] = f; };
  window.RTCPeerConnection.prototype.removeEventListener = function (n) { delete this.listeners[n]; };
  window.RTCPeerConnection.prototype.setRemoteDescription = function () { return new Promise(function () {}); };
  window.RTCPeerConnection.prototype.getStats = function () { return new Promise(function () {}); };
  window.RTCPeerConnection.prototype.close = function () {};
  return peers;
}
function streamWorld(peers) {
  var w = world({ local: stored() });
  fakePeers(peers);
  var v = w.els.video;
  v.videoWidth = 1024; v.videoHeight = 768; v.paused = false; v.currentTime = 0;
  v.play = function () { return { then: function (f) { f(); } }; };
  w.boot(); w.open();
  w.server({ type: 'paired', sessionId: SID });
  w.server({ type: 'offer', sessionId: SID, sdp: 'v=0' });
  return w;
}
function startPlaying(w, peers) {
  peers[peers.length - 1].fire('track', { track: { kind: 'video' }, streams: [{}] });
  w.els.video.listeners.playing();
}
function playingWorld() {
  var peers = [];
  var w = streamWorld(peers);
  startPlaying(w, peers);
  return w;
}

test('P42: tapping the playing video shows the overlay, which hides itself after 3 s', function () {
  var w = playingWorld();
  ok(/\bfullscreen\b/.test(window.document.body.className), window.document.body.className);
  eq(w.els.overlay.hidden, true);
  w.els.video.listeners.click();
  eq(w.els.overlay.hidden, false);
  eq(w.els['ov-meta'].textContent.indexOf('example-mac.local:8443') === 0, true, w.els['ov-meta'].textContent);
  w.advance(2900); eq(w.els.overlay.hidden, false);
  w.advance(200); eq(w.els.overlay.hidden, true);
});

test('P43: showing the overlay moves focus to Desconectar (VoiceOver reaches it); hiding it does not steal focus', function () {
  var w = playingWorld();
  eq(w.els['ov-disc-btn'].focused, 0);
  w.els.video.listeners.click();
  eq(w.els['ov-disc-btn'].focused, 1);
  w.els.video.listeners.click();
  eq(w.els['ov-disc-btn'].focused, 1);
});

test('P42: a second tap hides the overlay at once, and Desconectar in it ends the session (Pausado)', function () {
  var w = playingWorld();
  w.els.video.listeners.click(); w.els.video.listeners.click();
  eq(w.els.overlay.hidden, true);
  w.els.video.listeners.click();
  w.els['ov-disc-btn'].click();
  ok(/\bs-paused\b/.test(window.document.body.className), window.document.body.className);
  ok(!/\bfullscreen\b/.test(window.document.body.className));
  eq(w.els['screen-title'].textContent, 'Desconectado');
  eq(w.els['connect-btn'].textContent, 'Conectar');
  eq(w.els['last-field'].hidden, false);
  ok(/s/.test(w.els['last-value'].textContent), w.els['last-value'].textContent);
  eq(w.els.overlay.hidden, true);
});

test('P42: Diagnóstico opens from the overlay, shows details and Voltar returns to the video', function () {
  var w = playingWorld();
  w.els.video.listeners.click();
  w.els['ov-diag-btn'].click();
  ok(/\bs-diag\b/.test(window.document.body.className), window.document.body.className);
  ok(!/\bfullscreen\b/.test(window.document.body.className));
  eq(w.els['screen-title'].textContent, 'Detalhes da conexão');
  eq(w.els['diag-block'].hidden, false);
  eq(w.els.overlay.hidden, true);
  eq(w.els['dg-error'].textContent, 'nenhum');
  ok(w.els['dg-receiver'].textContent.indexOf('protocolo 1') >= 0, w.els['dg-receiver'].textContent);
  w.els['diag-back-btn'].click();
  ok(/\bfullscreen\b/.test(window.document.body.className), window.document.body.className);
  eq(w.els['diag-block'].hidden, true);
});

test('P42: Diagnóstico from a non-streaming screen, never shows the token, remembers the last error', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  w.server({ type: 'error', code: 'DISPLAY_FAILED', message: 'x' });
  eq(w.els['screen-cap'].textContent, 'Erro · DISPLAY_FAILED');
  eq(w.els['diag-open'].hidden, false);
  w.els['diag-open'].click();
  eq(w.els['dg-error'].textContent, 'DISPLAY_FAILED');
  ok(w.els.diag.textContent.indexOf(TOKEN) < 0);
  w.els['diag-back-btn'].click();
  eq(w.els['screen-title'].textContent, 'O Mac não conseguiu transmitir');
});

test('P42: Diagnóstico from a non-streaming screen, never shows the token, remembers the last error', function () {
  var w = world({ local: stored() }); w.boot(); w.open();
  w.server({ type: 'error', code: 'DISPLAY_FAILED', message: 'x' });
  eq(w.els['screen-cap'].textContent, 'Erro · DISPLAY_FAILED');
  eq(w.els['screen-title'].textContent, 'O Mac não conseguiu transmitir');
  eq(w.els['diag-open'].hidden, false);
  w.els['diag-open'].click();
  eq(w.els['dg-error'].textContent, 'DISPLAY_FAILED');
  ok(w.els.diag.textContent.indexOf(TOKEN) < 0);
  w.els['diag-back-btn'].click();
  eq(w.els['screen-title'].textContent, 'O Mac não conseguiu transmitir');
});

test('P42: autoplay blocked shows Toque para começar; Começar plays and the screen goes away', function () {
  var peers = [];
  var w = streamWorld(peers);
  var played = 0;
  w.els.video.play = function () { played++; return { then: function (good, bad) { if (played === 1) { bad(new Error('NotAllowed')); } else { good(); } } }; };
  peers[0].fire('track', { track: { kind: 'video' }, streams: [{}] });
  ok(/\bs-play\b/.test(window.document.body.className), window.document.body.className);
  eq(w.els['screen-title'].textContent, 'Toque para começar');
  eq(w.els['play-btn'].hidden, false);
  w.els['play-btn'].click();
  eq(played, 2);
  eq(w.els['play-btn'].hidden, true);
  w.els.video.listeners.playing();
  ok(/\bfullscreen\b/.test(window.document.body.className), window.document.body.className);
  ok(!/\bs-play\b/.test(window.document.body.className), window.document.body.className);
});

test('P42: a browser without WebRTC shows the incompatible screen and no way forward', function () {
  var w2 = world(); delete window.RTCPeerConnection;
  w2.boot();
  ok(/\bs-incompat\b/.test(window.document.body.className), window.document.body.className);
  eq(w2.els['screen-title'].textContent, 'Este navegador não consegue exibir');
  eq(w2.els.checks.hidden, false);
  eq(w2.els['connect-btn'].disabled, true);
  eq(w2.sockets.length, 0);
});

test('i18n: an English iPad gets English screens, and boot fills the static markup once', function () {
  var w = world({ lang: 'en-US' });
  var filled = 0;
  window.document.documentElement = { lang: 'xx' };
  window.document.querySelectorAll = function () { filled++; return []; };
  w.boot();
  eq(filled, 1); eq(window.document.documentElement.lang, 'en');
  eq(w.els['screen-title'].textContent, 'Pair this iPad');
  w.els['pin-input'].value = '12'; w.els['connect-btn'].click();
  eq(w.status(), 'Enter the 6-digit code shown on the Mac.');
});

// ---- SPIKE: touch control ----
function touchWorld(on) {
  var w = playingWorld(), v = w.els.video;
  window.document.documentElement = { clientWidth: 1024 }; window.innerWidth = 1024;
  v.getBoundingClientRect = function () { return { left: 0, top: 0, width: 1024, height: 748 }; };
  w.prevented = 0;
  w.touch = function (name, pts) {
    v.listeners['touch' + name]({ touches: pts.map(function (p) { return { clientX: p[0], clientY: p[1] }; }), preventDefault: function () { w.prevented++; } });
  };
  w.inputs = function () { return w.sockets[w.sockets.length - 1].sent.filter(function (m) { return m.type === 'input'; }); };
  if (on) { w.server({ type: 'input-state', enabled: true }); }
  return w;
}

test('touch: off by default, nothing is sent and the native click is kept', function () {
  var w = touchWorld(false);
  w.touch('start', [[512, 374]]); w.touch('end', []);
  eq(w.inputs().length, 0); eq(w.prevented, 0);
});

test('touch: a tap sends the fraction of the image (bars discounted) and suppresses the click', function () {
  var w = touchWorld(true);
  w.touch('start', [[512, 374]]); w.touch('end', []);
  eq(w.inputs().length, 1);
  var m = w.inputs()[0];
  eq([m.v, m.sessionId, m.kind, m.x, m.y, m.dx, m.dy], [1, SID, 'tap', 0.5, 0.5, 0, 0]);
  eq(w.prevented, 1); eq(w.els.overlay.hidden, true);
  w.touch('start', [[2, 374]]); w.touch('end', []); // side bar
  eq(w.inputs().length, 1);
});

test('touch: a drag scrolls in batches, in display points, and never clicks', function () {
  var w = touchWorld(true), sum = 0, i;
  w.touch('start', [[512, 374]]);
  for (i = 1; i <= 10; i++) { w.touch('move', [[512, 374 + i * 10]]); }
  eq(w.inputs().length, 0);
  w.advance(40); eq(w.inputs().length, 1);
  w.touch('move', [[512, 484]]); w.touch('end', []);
  w.inputs().forEach(function (m) { eq(m.kind, 'scroll'); eq(m.y, 0.5); sum += m.dy; });
  ok(Math.abs(sum - 110 * 768 / 748) < 0.001, String(sum));
});

test('touch: pinch and panning while zoomed stay with Safari; a zoomed tap still clicks', function () {
  var w = touchWorld(true);
  w.touch('start', [[400, 300]]); w.touch('start', [[400, 300], [600, 300]]);
  w.touch('move', [[300, 300], [700, 300]]); w.touch('end', [[300, 300]]); w.touch('move', [[200, 300]]); w.touch('end', []);
  eq(w.inputs().length, 0); eq(w.prevented, 0);
  window.innerWidth = 512;
  w.touch('start', [[400, 300]]); w.touch('move', [[450, 300]]); w.touch('end', []);
  eq(w.inputs().length, 0); eq(w.prevented, 0);
  w.touch('start', [[512, 374]]); w.touch('end', []);
  eq(w.inputs().length, 1);
});

test('touch: holding a corner opens the overlay, a tap then closes it without clicking; holding elsewhere never taps nor opens it', function () {
  var w = touchWorld(true);
  w.touch('start', [[1000, 20]]); w.advance(650);
  eq(w.els.overlay.hidden, false);
  w.touch('end', []); eq(w.inputs().length, 0);
  w.touch('start', [[512, 374]]); w.touch('end', []);
  eq(w.els.overlay.hidden, true); eq(w.inputs().length, 0);
  w.touch('start', [[512, 374]]); w.advance(650); w.touch('end', []);
  eq(w.els.overlay.hidden, true);
  eq(w.inputs().map(function (m) { return m.kind; }), ['right-click']);
});

test('touch: the real wiring stops inertia on control off, Diagnostics, hidden page, dropped socket or panel', function () {
  [function (w) { w.server({ type: 'input-state', enabled: false }); },
    function (w) { w.els['ov-diag-btn'].click(); },
    function (w) { window.document.hidden = true; w.docListeners.visibilitychange(); },
    function (w) { w.sockets[w.sockets.length - 1].onclose(); },
    function (w) { w.els.video.listeners.click(); }
  ].forEach(function (stop, n) {
    var w = touchWorld(true), socket = w.sockets[w.sockets.length - 1], i;
    var sent = function () { return socket.sent.filter(function (m) { return m.type === 'input'; }).length; };
    Date.now = function () { return w.now; };
    w.touch('start', [[512, 100]]);
    for (i = 1; i <= 6; i++) { w.advance(16); w.touch('move', [[512, 100 + i * 20]]); }
    w.touch('end', []);
    var released = sent();
    w.advance(100);
    ok(sent() > released, 'coasting ' + n);
    var count = sent();
    stop(w);
    w.advance(3000);
    eq(sent(), count, 'stopped ' + n);
  });
});

test('touch: holding sends a right-click input message', function () {
  var w = touchWorld(true);
  w.touch('start', [[512, 374]]); w.advance(650); w.touch('end', []);
  eq(w.inputs().length, 1);
  var m = w.inputs()[0];
  eq([m.sessionId, m.kind, m.x, m.y, m.dx, m.dy], [SID, 'right-click', 0.5, 0.5, 0, 0]);
});

test('touch: the Mac turning it off, or a dropped socket, restores the normal tap', function () {
  var w = touchWorld(true);
  w.server({ type: 'input-state', enabled: false });
  w.touch('start', [[512, 374]]); w.touch('end', []);
  eq(w.inputs().length, 0); eq(w.prevented, 0);
});
