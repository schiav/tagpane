// Receiver view (plan §2.4): the only file that touches the DOM elements. ES5, no innerHTML with data.
// Shows what the model says; the visual design lives in css/ (P41+).
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  var STATUS_MAX = 300;
  var OVERLAY_MS = 3000; // the streaming overlay hides itself after this long
  var OUTDATED_TEXT = 'Atualize: feche e abra o Tagpane';
  var REMEMBER_LIMIT_TEXT = 'Este iPad não será lembrado: limite de aparelhos.';
  // "Pareado" screen (prototype ?s=pareado). `ok` shows for ~1.5 s; the two warnings stay until Continuar.
  var PAIRED_TEXT = {
    ok: 'Este iPad agora conecta sozinho ao abrir o Tagpane. Não é preciso digitar o código de novo.',
    limit: REMEMBER_LIMIT_TEXT + ' Da próxima vez será preciso digitar um novo código.',
    savefail: 'Pareado, mas não foi possível guardar o pareamento neste iPad. Da próxima vez será preciso digitar um novo código.'
  };
  var PAIR_PROMPT = 'Digite o código de 6 dígitos mostrado no Mac e toque em Parear.';
  var APPROVE_LEAD = 'Clique em Aprovar no menu do Tagpane, na barra de menus do Mac.';

  var ICE_TEXT = {
    ICE_FAILED: 'Falha de conexão de mídia (ICE). Pareie novamente.',
    CONNECTION_LOST: 'Conexão de mídia perdida. Pareie novamente.'
  };
  var REASON_TEXT = {
    HOST_SLEEP: 'Mac em repouso.',
    NETWORK_CHANGED: 'A rede do Mac mudou.',
    DISPLAY_FAILED: 'Monitor do Mac indisponível.',
    ICE_FAILED: ICE_TEXT.ICE_FAILED,
    CONNECTION_LOST: 'Mac fora do ar ou em repouso.',
    RATE_LIMITED: 'Muitas tentativas. Aguarde.',
    HIDDEN: 'Em pausa enquanto o app está em segundo plano.'
  };
  var PAIR_TEXT = {
    DEVICE_REVOKED: 'Este iPad foi esquecido pelo Mac. Pareie de novo.',
    DEVICE_UNKNOWN: 'Este iPad foi esquecido pelo Mac. Pareie de novo.',
    AUTH_FAILED: 'Código incorreto ou expirado. Tente de novo.',
    USER_REJECTED: 'Conexão recusada no Mac.',
    TIMEOUT: 'Tempo esgotado. Peça um novo código no Mac.',
    BAD_MESSAGE: 'Não foi possível parear. Tente de novo.',
    CONNECTION_LOST: 'Conexão perdida durante o pareamento. Digite o código de novo.',
    BUSY: 'Outro aparelho está usando o Tagpane. Tente de novo quando ele desconectar.'
  };

  // Error screens by code (plan §1.3). `err` puts "Erro · CODE" in the caption; the others are expected
  // conditions (the Mac sleeping, the network changing) and keep the plain "Status" caption.
  var HDMI_LEAD = 'O monitor 1024 × 768 não foi encontrado ou está em outra resolução. Veja o menu do Tagpane no Mac.';
  var AUTO_LEAD = 'O iPad tenta de novo sozinho.';
  var ERROR_SCREEN = {
    DISPLAY_FAILED: { err: true, title: 'O Mac não conseguiu transmitir', lead: HDMI_LEAD },
    SOURCE_GONE: { err: true, title: 'O Mac não conseguiu transmitir', lead: HDMI_LEAD },
    PERMISSION_REQUIRED: { err: true, title: 'Falta uma permissão no Mac',
      lead: 'No Mac, abra Ajustes do Sistema › Privacidade e Segurança › Gravação de Tela e ative o Tagpane.' },
    CODEC_UNAVAILABLE: { err: true, title: 'O Mac não achou um codec de vídeo',
      lead: 'O Mac não tem um codec compatível com este iPad. Atualize o Tagpane no Mac.' },
    HELPER_EXITED: { err: true, title: 'O Mac parou de transmitir', lead: 'A captura de tela do Mac terminou. ' + AUTO_LEAD },
    INTERNAL_ERROR: { err: true, title: 'O Mac parou de transmitir', lead: 'O Mac encontrou um erro interno. ' + AUTO_LEAD },
    ICE_FAILED: { err: true, title: 'A conexão de vídeo falhou', lead: 'Não foi possível abrir o vídeo entre o Mac e o iPad. ' + AUTO_LEAD },
    SDP_FAILED: { err: true, title: 'A conexão de vídeo falhou', lead: 'Não foi possível abrir o vídeo entre o Mac e o iPad. ' + AUTO_LEAD },
    HOST_SLEEP: { err: false, title: 'O Mac foi para repouso', lead: 'Acorde o Mac. ' + AUTO_LEAD },
    NETWORK_CHANGED: { err: false, title: 'A rede do Mac mudou', lead: 'O Mac trocou de rede. O iPad reconecta sozinho em instantes.' },
    RATE_LIMITED: { err: false, title: 'Muitas tentativas', lead: 'Aguarde um instante. ' + AUTO_LEAD },
    HIDDEN: { err: false, title: 'Em pausa', lead: REASON_TEXT.HIDDEN },
    CONNECTION_LOST: { err: false, title: 'O Mac não respondeu',
      lead: 'Ele pode estar em repouso ou fora desta rede Wi-Fi. ' + AUTO_LEAD }
  };
  var CODE_RE = /^[A-Z][A-Z0-9_]{1,31}$/;

  function errorScreen(reason) {
    var e = ERROR_SCREEN[reason];
    if (e) { return { cap: e.err ? 'Erro · ' + reason : 'Status', title: e.title, lead: e.lead }; }
    if (!reason) { e = ERROR_SCREEN.CONNECTION_LOST; return { cap: 'Status', title: e.title, lead: e.lead }; }
    return { cap: CODE_RE.test(reason) && reason !== 'UNKNOWN' ? 'Erro · ' + reason : 'Status',
      title: 'Algo deu errado', lead: 'O Mac informou um erro. ' + AUTO_LEAD };
  }

  var REVOKED_LEAD = 'O Mac removeu este aparelho da lista. Para voltar a usar, pareie de novo.';
  var PLAY_LEAD = 'O iPad precisa de um toque para começar a exibir o vídeo.';
  var INCOMPAT_LEAD = 'O Tagpane precisa de recursos que não foram encontrados:';
  var PAUSED_LEAD = 'A transmissão foi encerrada neste iPad. O Mac continua pronto.';
  var REPLACED_LEAD = 'Outra sessão deste iPad assumiu a conexão.';
  var BUSY_LEAD = 'Outro aparelho está usando o Tagpane agora. Quando ele desconectar, este iPad entra sozinho.';

  // The message of the code form. Only the host's refusals are errors; being forgotten is not (the user already tapped
  // "Parear de novo"), and a code without its own text gets a generic one that names it (R-M5 M1, M3).
  function pairIsError(reason) {
    if (!reason || reason === 'DEVICE_REVOKED' || reason === 'DEVICE_UNKNOWN') { return false; }
    if (PAIR_TEXT[reason]) { return true; }
    return !REASON_TEXT[reason] && !!reason;
  }

  function pairMessage(reason) {
    if (!reason || reason === 'DEVICE_REVOKED' || reason === 'DEVICE_UNKNOWN') { return PAIR_PROMPT; }
    if (PAIR_TEXT[reason]) { return PAIR_TEXT[reason]; }
    if (REASON_TEXT[reason]) { return REASON_TEXT[reason] + ' Digite o código para parear de novo.'; }
    return 'Erro no Mac' + (CODE_RE.test(reason) && reason !== 'UNKNOWN' ? ' (' + reason + ')' : '') + '. Veja o menu do Tagpane.';
  }

  // Which screen a model shows (pure, tested in jsc). `d` is connection.describe(model); `o` holds the view-only
  // overrides: diag (Diagnóstico open), incompat (browser lacks features), needsPlay (autoplay blocked), revokedAck
  // (user tapped "Parear de novo"), lastSession (text for the Pausado screen). `lead` null = render() decides.
  function screenFor(model, d, o) {
    o = o || {};
    var st = model.state;
    var s = { name: 'idle', cap: 'Status', title: 'Tagpane', lead: null, showPin: false, showDots: false, showAttempt: false,
      attemptText: '', showLast: false, showNext: false, showContinue: false, error: false, disconnectLabel: 'Desconectar', connectLabel: null };
    if (o.diag) {
      s.name = 'diag'; s.cap = 'Diagnóstico'; s.title = 'Detalhes da conexão';
      return s;
    }
    if (o.incompat) {
      s.name = 'incompat'; s.cap = 'Diagnóstico'; s.title = 'Este navegador não consegue exibir'; s.lead = INCOMPAT_LEAD;
      return s;
    }
    if (o.paired && st === 'CONNECTING') {
      s.name = 'paired'; s.cap = 'Pareamento'; s.title = 'Pareado'; s.lead = PAIRED_TEXT[o.paired] || PAIRED_TEXT.ok;
      s.showNext = true; s.showContinue = o.paired !== 'ok'; s.error = o.paired !== 'ok';
      return s;
    }
    if (o.needsPlay && (st === 'CONNECTING' || st === 'STREAMING')) {
      s.name = 'play'; s.cap = 'Pronto'; s.title = 'Toque para começar'; s.lead = PLAY_LEAD;
      return s;
    }
    if (st === 'PAIR') {
      if ((model.reason === 'DEVICE_REVOKED' || model.reason === 'DEVICE_UNKNOWN') && !o.revokedAck) {
        s.name = 'revoked'; s.cap = 'Pareamento'; s.title = 'Este iPad foi esquecido'; s.lead = REVOKED_LEAD;
        s.connectLabel = 'Parear de novo';
        return s;
      }
      s.name = 'pair'; s.cap = 'Tagpane · pareamento'; s.title = 'Parear este iPad'; s.showPin = true;
      s.error = pairIsError(model.reason);
    } else if (st === 'AWAITING_APPROVAL') {
      s.name = 'approve'; s.cap = 'Pareamento'; s.title = 'Aprove no Mac'; s.lead = APPROVE_LEAD; s.disconnectLabel = 'Cancelar';
    } else if (st === 'CONNECTING') {
      s.name = 'connect'; s.title = 'Conectando ao Mac…'; s.showDots = true;
    } else if (st === 'RETRY') {
      var e = errorScreen(model.reason);
      s.name = 'retry'; s.cap = e.cap; s.title = e.title; s.lead = e.lead;
    } else if (st === 'BUSY') {
      s.name = 'busy'; s.title = 'Monitor em uso'; s.lead = BUSY_LEAD;
    } else if (st === 'PAUSED') {
      s.name = 'paused'; s.title = 'Desconectado';
      s.lead = model.reason === 'REPLACED' ? REPLACED_LEAD : PAUSED_LEAD;
      s.showLast = model.reason !== 'REPLACED' && !!o.lastSession;
    } else if (st === 'FATAL') {
      s.title = 'Não é possível continuar';
      if (model.reason !== 'RECEIVER_OUTDATED') {
        if (model.reason && CODE_RE.test(model.reason)) { s.cap = 'Erro · ' + model.reason; }
        s.lead = 'Este navegador ou conexão não é compatível. Não é possível continuar.'; }
    }
    if ((st === 'CONNECTING' || st === 'RETRY' || st === 'BUSY') && d && d.attempt > 0) {
      s.showAttempt = true;
      s.attemptText = String(d.attempt) + (d.nextInSeconds === null || d.nextInSeconds === undefined ? '' : ' · próxima em ' + d.nextInSeconds + ' s');
    }
    return s;
  }

  // "29 fps · 1,4 Mbps" from two consecutive stats samples (prev may be null: no bitrate yet).
  function rateText(prev, cur) {
    if (!cur) { return '—'; }
    var fps = (typeof cur.fps === 'number' && isFinite(cur.fps)) ? Math.round(cur.fps) + ' fps' : '— fps';
    var out = fps;
    if (prev && typeof cur.bytesReceived === 'number' && typeof prev.bytesReceived === 'number') {
      var dt = (cur.timestampMs - prev.timestampMs) / 1000;
      var db = cur.bytesReceived - prev.bytesReceived;
      if (dt > 0 && db >= 0) { out += ' · ' + (Math.round(db * 8 / dt / 1e5) / 10).toFixed(1).replace('.', ',') + ' Mbps'; }
    }
    return out;
  }

  // "45 s", "12 min", "1 h 05 min".
  function durationText(ms) {
    var s = Math.floor((ms > 0 ? ms : 0) / 1000);
    if (s < 60) { return s + ' s'; }
    var m = Math.floor(s / 60);
    if (m < 60) { return m + ' min'; }
    var mm = m % 60;
    return Math.floor(m / 60) + ' h ' + (mm < 10 ? '0' : '') + mm + ' min';
  }

  var ICE_LABEL = { connected: 'conectado', completed: 'conectado', checking: 'verificando', new: 'novo',
    disconnected: 'desconectado', failed: 'falhou', closed: 'fechado' };

  // "iPad · iOS 12.5.8" from the user agent; a neutral label when it can't be read.
  function deviceLabel(ua) {
    var m = /\((iPad|iPhone|iPod)[^)]*?OS (\d+)_(\d+)(?:_(\d+))?/.exec(String(ua || ''));
    if (!m) { return 'Este aparelho'; }
    return m[1] + ' · iOS ' + m[2] + '.' + m[3] + (m[4] ? '.' + m[4] : '');
  }

  // doc: the document; returns the view. Handlers are registered with on*(fn).
  function create(doc) {
    var pinInput = doc.getElementById('pin-input');
    var pinLabel = doc.getElementById('pin-label');
    var connectBtn = doc.getElementById('connect-btn');
    var disconnectBtn = doc.getElementById('disconnect-btn');
    var statusEl = doc.getElementById('status');
    var diagEl = doc.getElementById('diag');
    var video = doc.getElementById('video');
    var playBtn = doc.getElementById('play-btn');
    var rxStatsEl = doc.getElementById('rx-stats');
    var capEl = doc.getElementById('screen-cap');
    var titleEl = doc.getElementById('screen-title');
    var dotsEl = doc.getElementById('dots');
    var deviceField = doc.getElementById('device-field');
    var deviceEl = doc.getElementById('device-name');
    var macEl = doc.getElementById('mac-name');
    var attemptField = doc.getElementById('attempt-field');
    var attemptEl = doc.getElementById('attempt-value');
    var lastField = doc.getElementById('last-field');
    var lastEl = doc.getElementById('last-value');
    var checksEl = doc.getElementById('checks');
    var diagBlock = doc.getElementById('diag-block');
    var overlay = doc.getElementById('overlay');
    var ovRate = doc.getElementById('ov-rate');
    var ovMeta = doc.getElementById('ov-meta');
    var ovDiagBtn = doc.getElementById('ov-diag-btn');
    var ovDiscBtn = doc.getElementById('ov-disc-btn');
    var diagOpenBtn = doc.getElementById('diag-open');
    var diagBackBtn = doc.getElementById('diag-back-btn');
    var continueBtn = doc.getElementById('continue-btn');
    var nextField = doc.getElementById('next-field');
    var nextEl = doc.getElementById('next-value');
    var screenName = 'idle';
    var pinError = false;

    // T08/P42: with video playing the page becomes just the video (body class fullscreen); tapping the video
    // shows the overlay (rate, Diagnóstico, Desconectar), which hides itself after OVERLAY_MS.
    // No Fullscreen API: on iOS 12 it only exists for the native player.
    var fullscreen = false;
    var uiShown = false;
    var overlayTimer = null;
    var diagOpen = false;
    var incompat = false;
    var needsPlay = false;
    var revokedAck = false;
    var lastSession = '';
    var lastError = '';
    var startedAt = 0;
    var prevSample = null;
    var curSample = null;
    var lastModel = null;
    var lastD = null;
    var pairedKind = null; // null | 'ok' | 'limit' | 'savefail' (the "Pareado" screen)

    function setStatus(text) {
      statusEl.textContent = String(text).slice(0, STATUS_MAX);
    }

    function setText(el, text) { if (el) { el.textContent = text; } }
    function setHidden(el, hide) { if (el) { el.hidden = !!hide; } }
    function now() { return Date.now(); }

    // Fixed texts that don't depend on the model: the device and the Mac name.
    function fillIdentity() {
      var loc = root.location;
      setText(deviceEl, deviceLabel(root.navigator && root.navigator.userAgent));
      setText(macEl, (loc && (loc.hostname || loc.host)) || '');
    }

    function applyScreen(s) {
      screenName = s.name;
      pinError = s.error;
      setText(capEl, s.cap);
      setText(titleEl, s.title);
      setHidden(deviceField, !(s.name === 'pair' || s.name === 'incompat'));
      setHidden(dotsEl, !s.showDots);
      setHidden(attemptField, !s.showAttempt);
      setText(attemptEl, s.attemptText);
      setHidden(lastField, !s.showLast);
      setHidden(nextField, !s.showNext);
      setText(nextEl, 'Conectando…');
      setHidden(continueBtn, !s.showContinue);
      setText(lastEl, lastSession);
      setHidden(checksEl, s.name !== 'incompat');
      setHidden(diagBlock, s.name !== 'diag');
      setText(disconnectBtn, s.disconnectLabel);
      if (s.lead !== null && s.lead !== undefined) { setStatus(s.lead); }
      if (statusEl.className !== undefined) { statusEl.className = s.error ? 'lead err' : 'lead'; }
      applyBodyClass();
    }

    function overlayVisible() { return fullscreen && uiShown && !diagOpen; }

    function applyBodyClass() {
      var body = doc.body;
      if (!body) { return; }
      var cls = 's-' + screenName + (pinError ? ' pin-error' : '');
      body.className = (fullscreen && !diagOpen) ? 'fullscreen ' + cls : cls;
      setHidden(overlay, !overlayVisible());
      // "Diagnóstico" link under the tag: not while it is already open or the video owns the page.
      setHidden(diagOpenBtn, diagOpen || fullscreen);
    }

    function refreshOverlay() {
      setText(ovRate, rateText(prevSample, curSample));
      setText(ovMeta, (macEl ? macEl.textContent : '') + (startedAt ? ' · há ' + durationText(now() - startedAt) : ''));
    }

    function clearOverlayTimer() {
      if (overlayTimer !== null) { root.clearTimeout(overlayTimer); overlayTimer = null; }
    }

    function hideOverlay() {
      clearOverlayTimer();
      uiShown = false;
      applyBodyClass();
    }

    function showOverlay() {
      clearOverlayTimer();
      uiShown = true;
      refreshOverlay();
      applyBodyClass();
      // P43: the overlay hides itself, but a tap shows it and VoiceOver users land on Desconectar.
      if (ovDiscBtn && ovDiscBtn.focus) { ovDiscBtn.focus(); }
      armOverlayTimer();
    }

    // R-M5 M2: the overlay stays while one of its buttons has the focus (VoiceOver, keyboard); WCAG 2.2.1.
    function overlayHasFocus() {
      var a = doc.activeElement;
      return !!a && (a === ovDiscBtn || a === ovDiagBtn);
    }

    function armOverlayTimer() {
      overlayTimer = root.setTimeout(function () {
        overlayTimer = null;
        if (overlayHasFocus()) { armOverlayTimer(); } else { hideOverlay(); }
      }, OVERLAY_MS);
    }

    function setFullscreen(on) {
      on = !!on;
      if (on && !fullscreen) { startedAt = now(); prevSample = null; curSample = null; }
      if (!on && fullscreen && startedAt) {
        lastSession = durationText(now() - startedAt) + (curSample && typeof curSample.fps === 'number' && isFinite(curSample.fps) ? ' · ' + Math.round(curSample.fps) + ' fps' : '');
        startedAt = 0;
      }
      fullscreen = on;
      clearOverlayTimer();
      uiShown = false;
      if (!on) { diagOpen = false; }
      applyBodyClass();
    }

    function toggleUi() {
      if (!fullscreen) { return; }
      if (uiShown) { hideOverlay(); } else { showOverlay(); }
    }

    function showPlay(show) {
      needsPlay = !!show;
      setHidden(playBtn, !show);
      if (lastModel) { applyScreen(screenFor(lastModel, lastD, opts())); }
    }

    function setStats(text) {
      if (rxStatsEl) { rxStatsEl.textContent = text; }
    }

    // Structured stats sample from media.js (the one sent to the Mac): feeds the overlay and Diagnóstico.
    function setSample(sample) {
      prevSample = curSample;
      curSample = sample;
      if (overlayVisible()) { refreshOverlay(); }
      if (diagOpen) { renderDiagGrid(); }
    }

    var diagCaps = null;

    function renderDiag(caps) {
      diagCaps = caps;
      var lines = [];
      var keys = ['secureContext', 'rtcPeerConnection', 'mediaStream', 'videoSrcObject', 'promises', 'getStats'];
      var names = { secureContext: 'secureContext', rtcPeerConnection: 'RTCPeerConnection', mediaStream: 'MediaStream',
        videoSrcObject: 'video.srcObject', promises: 'Promise', getStats: 'getStats' };
      var i;
      for (i = 0; i < keys.length; i++) {
        lines.push(names[keys[i]] + ': ' + String(caps[keys[i]]));
      }
      lines.push('userAgent: ' + caps.userAgent);
      setText(diagEl, lines.join('\n'));
    }

    // Lists what the browser lacks (and what it has) on the "Navegador incompatível" screen.
    function showIncompatible(caps) {
      incompat = true;
      if (checksEl && typeof doc.createElement === 'function') {
        var items = [['RTCPeerConnection (WebRTC)', caps.rtcPeerConnection], ['MediaStream', caps.mediaStream],
          ['video.srcObject', caps.videoSrcObject], ['Promise', caps.promises]];
        var i, li, b;
        while (checksEl.firstChild) { checksEl.removeChild(checksEl.firstChild); }
        for (i = 0; i < items.length; i++) {
          li = doc.createElement('li');
          li.className = items[i][1] ? 'good' : 'bad';
          b = doc.createElement('b');
          b.textContent = items[i][1] ? 'OK' : 'Ausente';
          li.appendChild(b);
          li.appendChild(doc.createTextNode(' ' + items[i][0]));
          checksEl.appendChild(li);
        }
      }
      if (lastModel) { applyScreen(screenFor(lastModel, lastD, opts())); } else { applyScreen(screenFor({ state: 'BOOT' }, null, opts())); }
    }

    function put(id, text) { setText(doc.getElementById(id), text); }

    function renderDiagGrid() {
      var c = curSample;
      var caps = diagCaps || {};
      put('dg-receiver', String(caps.receiverVersion || 'dev') + ' · protocolo ' + String(IMM.protocol ? IMM.protocol.VERSION : '?'));
      put('dg-mac', macEl ? macEl.textContent : '');
      put('dg-video', c && c.videoWidth ? (c.codec ? c.codec.replace(/^video\//i, '') + ' · ' : '') + c.videoWidth + ' × ' + c.videoHeight : '—');
      put('dg-rate', rateText(prevSample, c));
      put('dg-ice', c ? (ICE_LABEL[c.iceState] || String(c.iceState)) : '—');
      put('dg-loss', c && typeof c.packetsLost === 'number' ? c.packetsLost + ' pacotes' : '—');
      put('dg-error', lastError || 'nenhum');
      put('dg-session', startedAt ? durationText(now() - startedAt) : (lastSession || '—'));
    }

    function openDiag() {
      diagOpen = true;
      clearOverlayTimer();
      uiShown = false;
      renderDiagGrid();
      applyScreen(screenFor(lastModel || { state: 'BOOT' }, lastD, opts()));
    }

    function closeDiag() {
      diagOpen = false;
      if (lastModel) { applyScreen(screenFor(lastModel, lastD, opts())); } else { applyScreen(screenFor({ state: 'BOOT' }, null, opts())); }
    }

    function opts() {
      return { diag: diagOpen, incompat: incompat, needsPlay: needsPlay, paired: pairedKind, revokedAck: revokedAck, lastSession: lastSession };
    }

    // Shows the connection model's state; `d` is connection.describe(model).
    function render(model, d) {
      var st = model.state;
      lastModel = model;
      lastD = d;
      if (model.reason && model.reason !== 'USER_STOP' && model.reason !== 'HIDDEN') { lastError = String(model.reason).slice(0, 32); }
      if (st !== 'PAIR') { revokedAck = false; }
      if (st !== 'CONNECTING') { pairedKind = null; }
      if (st !== 'CONNECTING' && st !== 'STREAMING') { needsPlay = false; setHidden(playBtn, true); }
      var s = screenFor(model, d, opts());
      var inPair = st === 'PAIR';
      var showPin = inPair && s.name === 'pair';
      applyScreen(s);
      pinInput.disabled = !showPin;
      pinInput.hidden = !showPin;
      if (pinLabel) { pinLabel.hidden = !showPin; }
      disconnectBtn.disabled = !(st === 'CONNECTING' || st === 'AWAITING_APPROVAL' || st === 'STREAMING' || st === 'RETRY' || st === 'BUSY');
      connectBtn.disabled = st === 'BOOT' || st === 'CONNECTING' || st === 'AWAITING_APPROVAL' || st === 'STREAMING' || st === 'FATAL';
      connectBtn.textContent = s.connectLabel || (inPair ? 'Parear' : (st === 'RETRY' || st === 'BUSY') ? 'Tentar agora' : 'Conectar');
      if (s.lead !== null) { return; }
      if (st === 'PAIR') {
        setStatus(pairMessage(model.reason));
      } else if (st === 'CONNECTING') {
        setStatus(model.rememberLimit ? REMEMBER_LIMIT_TEXT : model.mode === 'resume' ? 'Conectando…' : 'Conectando ao Mac…');
      }
    }

    // The "Pareado" screen: kind null clears it. Sticky kinds ('limit', 'savefail') wait for Continuar.
    function showPaired(kind) {
      pairedKind = kind || null;
      if (lastModel) { render(lastModel, lastD); }
    }

    // "Parear de novo" on the revoked screen: shows the code form without touching the model.
    function ackRevoked() {
      if (screenName !== 'revoked') { return false; }
      revokedAck = true;
      if (lastModel) { render(lastModel, lastD); }
      return true;
    }

    fillIdentity();
    if (video) { video.addEventListener('click', toggleUi); }
    if (ovDiagBtn) { ovDiagBtn.addEventListener('click', openDiag); }
    if (diagOpenBtn) { diagOpenBtn.addEventListener('click', openDiag); }
    if (diagBackBtn) { diagBackBtn.addEventListener('click', closeDiag); }

    return {
      video: video,
      setStatus: setStatus,
      setFullscreen: setFullscreen,
      showPlay: showPlay,
      setStats: setStats,
      setSample: setSample,
      renderDiag: renderDiag,
      showIncompatible: showIncompatible,
      ackRevoked: ackRevoked,
      showPaired: showPaired,
      pairedSticky: function () { return pairedKind === 'limit' || pairedKind === 'savefail'; },
      onContinue: function (fn) { if (continueBtn) { continueBtn.addEventListener('click', fn); } },
      render: render,
      pinValue: function () { return String(pinInput.value); },
      clearPin: function () { pinInput.value = ''; },
      disableConnect: function () { connectBtn.disabled = true; },
      onConnect: function (fn) { connectBtn.addEventListener('click', fn); },
      onDisconnect: function (fn) {
        disconnectBtn.addEventListener('click', fn);
        if (ovDiscBtn) { ovDiscBtn.addEventListener('click', fn); }
      },
      onPlay: function (fn) { if (playBtn) { playBtn.addEventListener('click', fn); } },
      onVideo: function (names, fn) {
        var i;
        if (!video) { return; }
        for (i = 0; i < names.length; i++) { video.addEventListener(names[i], fn); }
      }
    };
  }

  // F-GP3: the focus ring shows only for keyboard navigation (Tab/arrows add body.kbd-nav; touch/mouse remove it).
  // Safari 12 has no :focus-visible, and a tap leaves :focus on the button. VoiceOver draws its own cursor.
  var NAV_KEYS = { 9: 1, 37: 1, 38: 1, 39: 1, 40: 1 };
  var NAV_NAMES = { Tab: 1, ArrowLeft: 1, ArrowUp: 1, ArrowRight: 1, ArrowDown: 1, Left: 1, Up: 1, Right: 1, Down: 1 };
  function trackKeyboard(doc) {
    var body = doc && doc.body;
    if (!body || !body.classList || typeof doc.addEventListener !== 'function') { return false; }
    doc.addEventListener('keydown', function (e) {
      if (e && (NAV_NAMES[e.key] === 1 || NAV_KEYS[e.keyCode] === 1)) { body.classList.add('kbd-nav'); }
    }, true);
    function off() { body.classList.remove('kbd-nav'); }
    doc.addEventListener('touchstart', off, true);
    doc.addEventListener('mousedown', off, true);
    return true;
  }

  IMM.ui = {
    trackKeyboard: trackKeyboard,
    create: create,
    screenFor: screenFor,
    deviceLabel: deviceLabel,
    rateText: rateText,
    durationText: durationText,
    OVERLAY_MS: OVERLAY_MS,
    OUTDATED_TEXT: OUTDATED_TEXT,
    REMEMBER_LIMIT_TEXT: REMEMBER_LIMIT_TEXT,
    PAIRED_TEXT: PAIRED_TEXT,
    ICE_TEXT: ICE_TEXT
  };
})(typeof window !== 'undefined' ? window : this);
