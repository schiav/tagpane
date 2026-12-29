// Receiver view (plan §2.4): the only file that touches the DOM elements. ES5, no innerHTML with data.
// Shows what the model says; the visual design lives in css/ (P41+).
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  var STATUS_MAX = 300;
  var OVERLAY_MS = 3000; // the streaming overlay hides itself after this long

  // All user-visible text comes from i18n.js (en/pt-BR); this file keeps the codes and the logic.
  function t(key, params) { return IMM.i18n.t(key, params); }

  // "Paired" screen (prototype ?s=pareado). `ok` shows for ~1.5 s; the two warnings stay until Continue.
  var PAIRED_KEY = { ok: 'lead.paired.ok', limit: 'lead.paired.limit', savefail: 'lead.paired.savefail' };

  // Short reasons shown in the code form after a drop (the message of the code form, see pairMessage).
  var REASON_KEY = {
    HOST_SLEEP: 'reason.HOST_SLEEP',
    NETWORK_CHANGED: 'reason.NETWORK_CHANGED',
    DISPLAY_FAILED: 'reason.DISPLAY_FAILED',
    ICE_FAILED: 'reason.ICE_FAILED',
    CONNECTION_LOST: 'reason.CONNECTION_LOST',
    RATE_LIMITED: 'reason.RATE_LIMITED',
    HIDDEN: 'reason.HIDDEN'
  };
  var PAIR_KEY = {
    DEVICE_REVOKED: 'pair.DEVICE_REVOKED',
    DEVICE_UNKNOWN: 'pair.DEVICE_REVOKED',
    AUTH_FAILED: 'pair.AUTH_FAILED',
    USER_REJECTED: 'pair.USER_REJECTED',
    TIMEOUT: 'pair.TIMEOUT',
    BAD_MESSAGE: 'pair.BAD_MESSAGE',
    CONNECTION_LOST: 'pair.CONNECTION_LOST',
    BUSY: 'pair.BUSY'
  };

  // Error screens by code (plan §1.3). `err` puts "Error · CODE" in the caption; the others are expected
  // conditions (the Mac sleeping, the network changing) and keep the plain "Status" caption.
  // `title`/`lead` are dictionary keys; `auto` appends "The iPad will try again on its own."
  var ERROR_SCREEN = {
    DISPLAY_FAILED: { err: true, title: 'err.display.title', lead: 'lead.hdmi' },
    SOURCE_GONE: { err: true, title: 'err.display.title', lead: 'lead.hdmi' },
    PERMISSION_REQUIRED: { err: true, title: 'err.permission.title', lead: 'err.permission.lead' },
    CODEC_UNAVAILABLE: { err: true, title: 'err.codec.title', lead: 'err.codec.lead' },
    HELPER_EXITED: { err: true, title: 'err.stopped.title', lead: 'err.helper.lead', auto: true },
    INTERNAL_ERROR: { err: true, title: 'err.stopped.title', lead: 'err.internal.lead', auto: true },
    ICE_FAILED: { err: true, title: 'err.video.title', lead: 'err.video.lead', auto: true },
    SDP_FAILED: { err: true, title: 'err.video.title', lead: 'err.video.lead', auto: true },
    HOST_SLEEP: { err: false, title: 'err.sleep.title', lead: 'err.sleep.lead', auto: true },
    NETWORK_CHANGED: { err: false, title: 'err.network.title', lead: 'err.network.lead' },
    RATE_LIMITED: { err: false, title: 'err.rate.title', lead: 'err.rate.lead', auto: true },
    HIDDEN: { err: false, title: 'err.hidden.title', lead: 'reason.HIDDEN' },
    CONNECTION_LOST: { err: false, title: 'err.lost.title', lead: 'err.lost.lead', auto: true }
  };
  var CODE_RE = /^[A-Z][A-Z0-9_]{1,31}$/;

  function errorLead(e) { return t(e.lead) + (e.auto ? ' ' + t('lead.auto') : ''); }

  function errorScreen(reason) {
    var e = ERROR_SCREEN[reason];
    if (e) { return { cap: e.err ? t('cap.error', { code: reason }) : t('cap.status'), title: t(e.title), lead: errorLead(e) }; }
    if (!reason) { e = ERROR_SCREEN.CONNECTION_LOST; return { cap: t('cap.status'), title: t(e.title), lead: errorLead(e) }; }
    return { cap: CODE_RE.test(reason) && reason !== 'UNKNOWN' ? t('cap.error', { code: reason }) : t('cap.status'),
      title: t('title.generic'), lead: t('err.generic.lead') + ' ' + t('lead.auto') };
  }

  // The message of the code form. Only the host's refusals are errors; being forgotten is not (the user already tapped
  // "Pair again"), and a code without its own text gets a generic one that names it (R-M5 M1, M3).
  function pairIsError(reason) {
    if (!reason || reason === 'DEVICE_REVOKED' || reason === 'DEVICE_UNKNOWN') { return false; }
    if (PAIR_KEY[reason]) { return true; }
    return !REASON_KEY[reason] && !!reason;
  }

  function pairMessage(reason) {
    if (!reason || reason === 'DEVICE_REVOKED' || reason === 'DEVICE_UNKNOWN') { return t('lead.pair'); }
    if (PAIR_KEY[reason]) { return t(PAIR_KEY[reason]); }
    if (REASON_KEY[reason]) { return t(REASON_KEY[reason]) + ' ' + t('pair.again'); }
    return CODE_RE.test(reason) && reason !== 'UNKNOWN' ? t('pair.macErrorCode', { code: reason }) : t('pair.macError');
  }

  // Which screen a model shows (pure, tested in jsc). `d` is connection.describe(model); `o` holds the view-only
  // overrides: diag (Diagnostics open), incompat (browser lacks features), needsPlay (autoplay blocked), revokedAck
  // (user tapped "Pair again"), lastSession (text for the Disconnected screen). `lead` null = render() decides.
  function screenFor(model, d, o) {
    o = o || {};
    var st = model.state;
    var s = { name: 'idle', cap: t('cap.status'), title: t('title.idle'), lead: null, showPin: false, showDots: false, showAttempt: false,
      attemptText: '', showLast: false, showNext: false, showContinue: false, error: false, disconnectLabel: t('btn.disconnect'), connectLabel: null };
    if (o.diag) {
      s.name = 'diag'; s.cap = t('cap.diag'); s.title = t('title.diag');
      return s;
    }
    if (o.incompat) {
      s.name = 'incompat'; s.cap = t('cap.diag'); s.title = t('title.incompat'); s.lead = t('lead.incompat');
      return s;
    }
    if (o.paired && st === 'CONNECTING') {
      s.name = 'paired'; s.cap = t('cap.pairing'); s.title = t('title.paired'); s.lead = t(PAIRED_KEY[o.paired] || PAIRED_KEY.ok);
      s.showNext = true; s.showContinue = o.paired !== 'ok'; s.error = o.paired !== 'ok';
      return s;
    }
    if (o.needsPlay && (st === 'CONNECTING' || st === 'STREAMING')) {
      s.name = 'play'; s.cap = t('cap.ready'); s.title = t('title.play'); s.lead = t('lead.play');
      return s;
    }
    if (st === 'PAIR') {
      if ((model.reason === 'DEVICE_REVOKED' || model.reason === 'DEVICE_UNKNOWN') && !o.revokedAck) {
        s.name = 'revoked'; s.cap = t('cap.pairing'); s.title = t('title.revoked'); s.lead = t('lead.revoked');
        s.connectLabel = t('btn.pairAgain');
        return s;
      }
      s.name = 'pair'; s.cap = t('cap.pair'); s.title = t('title.pair'); s.showPin = true;
      s.error = pairIsError(model.reason);
    } else if (st === 'AWAITING_APPROVAL') {
      s.name = 'approve'; s.cap = t('cap.pairing'); s.title = t('title.approve'); s.lead = t('lead.approve'); s.disconnectLabel = t('btn.cancel');
    } else if (st === 'CONNECTING') {
      s.name = 'connect'; s.title = t('title.connecting'); s.showDots = true;
    } else if (st === 'RETRY') {
      var e = errorScreen(model.reason);
      s.name = 'retry'; s.cap = e.cap; s.title = e.title; s.lead = e.lead;
    } else if (st === 'BUSY') {
      s.name = 'busy'; s.title = t('title.busy'); s.lead = t('lead.busy');
    } else if (st === 'PAUSED') {
      s.name = 'paused'; s.title = t('title.paused');
      s.lead = model.reason === 'REPLACED' ? t('lead.replaced') : t('lead.paused');
      s.showLast = model.reason !== 'REPLACED' && !!o.lastSession;
    } else if (st === 'FATAL') {
      s.title = t('title.fatal');
      if (model.reason !== 'RECEIVER_OUTDATED') {
        if (model.reason && CODE_RE.test(model.reason)) { s.cap = t('cap.error', { code: model.reason }); }
        s.lead = t('lead.fatal'); }
    }
    if ((st === 'CONNECTING' || st === 'RETRY' || st === 'BUSY') && d && d.attempt > 0) {
      s.showAttempt = true;
      s.attemptText = d.nextInSeconds === null || d.nextInSeconds === undefined ? String(d.attempt) : t('attempt.next', { n: d.attempt, s: d.nextInSeconds });
    }
    return s;
  }

  // "29 fps · 1.4 Mbps" (decimal comma in pt-BR) from two consecutive stats samples (prev may be null: no bitrate yet).
  function rateText(prev, cur) {
    if (!cur) { return '—'; }
    var fps = (typeof cur.fps === 'number' && isFinite(cur.fps)) ? Math.round(cur.fps) + ' fps' : '— fps';
    var out = fps;
    if (prev && typeof cur.bytesReceived === 'number' && typeof prev.bytesReceived === 'number') {
      var dt = (cur.timestampMs - prev.timestampMs) / 1000;
      var db = cur.bytesReceived - prev.bytesReceived;
      if (dt > 0 && db >= 0) { out += ' · ' + (Math.round(db * 8 / dt / 1e5) / 10).toFixed(1).replace('.', t('num.decimal')) + ' Mbps'; }
    }
    return out;
  }

  // "45 s", "12 min", "1 h 05 min" (the units are the same in both languages).
  function durationText(ms) {
    var s = Math.floor((ms > 0 ? ms : 0) / 1000);
    if (s < 60) { return s + ' s'; }
    var m = Math.floor(s / 60);
    if (m < 60) { return m + ' min'; }
    var mm = m % 60;
    return Math.floor(m / 60) + ' h ' + (mm < 10 ? '0' : '') + mm + ' min';
  }

  var ICE_KEY = { connected: 'ice.connected', completed: 'ice.connected', checking: 'ice.checking', new: 'ice.new',
    disconnected: 'ice.disconnected', failed: 'ice.failed', closed: 'ice.closed' };

  // "iPad · iOS 12.5.8" from the user agent; a neutral label when it can't be read.
  function deviceLabel(ua) {
    var m = /\((iPad|iPhone|iPod)[^)]*?OS (\d+)_(\d+)(?:_(\d+))?/.exec(String(ua || ''));
    if (!m) { return t('device.generic'); }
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
    // shows the overlay (rate, Diagnostics, Disconnect), which hides itself after OVERLAY_MS.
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
    var pairedKind = null; // null | 'ok' | 'limit' | 'savefail' (the "Paired" screen)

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
      setText(nextEl, t('status.connecting'));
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
      // "Diagnostics" link under the tag: not while it is already open or the video owns the page.
      setHidden(diagOpenBtn, diagOpen || fullscreen);
    }

    function refreshOverlay() {
      setText(ovRate, rateText(prevSample, curSample));
      setText(ovMeta, (macEl ? macEl.textContent : '') + (startedAt ? t('overlay.since', { d: durationText(now() - startedAt) }) : ''));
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
      // P43: the overlay hides itself, but a tap shows it and VoiceOver users land on Disconnect.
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

    // Structured stats sample from media.js (the one sent to the Mac): feeds the overlay and Diagnostics.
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

    // Lists what the browser lacks (and what it has) on the "Incompatible browser" screen.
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
          b.textContent = items[i][1] ? t('check.ok') : t('check.missing');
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
      put('dg-receiver', t('diag.receiver', { version: String(caps.receiverVersion || 'dev'), protocol: String(IMM.protocol ? IMM.protocol.VERSION : '?') }));
      put('dg-mac', macEl ? macEl.textContent : '');
      put('dg-video', c && c.videoWidth ? (c.codec ? c.codec.replace(/^video\//i, '') + ' · ' : '') + c.videoWidth + ' × ' + c.videoHeight : '—');
      put('dg-rate', rateText(prevSample, c));
      put('dg-ice', c ? (ICE_KEY[c.iceState] ? t(ICE_KEY[c.iceState]) : String(c.iceState)) : '—');
      put('dg-loss', c && typeof c.packetsLost === 'number' ? t('diag.packets', { n: c.packetsLost }) : '—');
      put('dg-error', lastError || t('diag.none'));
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
      connectBtn.textContent = s.connectLabel || (inPair ? t('btn.pair') : (st === 'RETRY' || st === 'BUSY') ? t('btn.retry') : t('btn.connect'));
      if (s.lead !== null) { return; }
      if (st === 'PAIR') {
        setStatus(pairMessage(model.reason));
      } else if (st === 'CONNECTING') {
        setStatus(model.rememberLimit ? t('lead.rememberLimit') : model.mode === 'resume' ? t('status.connecting') : t('title.connecting'));
      }
    }

    // The "Paired" screen: kind null clears it. Sticky kinds ('limit', 'savefail') wait for Continue.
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
      overlayVisible: overlayVisible,
      diagVisible: function () { return diagOpen; },
      toggleOverlay: toggleUi,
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
    OVERLAY_MS: OVERLAY_MS
  };
})(typeof window !== 'undefined' ? window : this);
