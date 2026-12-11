// Receiver media (plan §2.4): one RTCPeerConnection per session, no renegotiation; <video>, stats, local
// failure detection. ES5. Talks to the rest through `deps`:
//   ui, send(obj), dispatch(event), sessionId() -> id of the paired session or null.
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  var ICE_GATHER_TIMEOUT_MS = 10000;
  var STATS_INTERVAL_MS = 5000;
  var DISCONNECT_GRACE_MS = 5000;
  var PLAY_HINT = 'O iPad precisa de um toque para começar a exibir o vídeo.';

  function numOrNull(v) {
    return (typeof v === 'number' && isFinite(v)) ? v : null;
  }

  function create(deps) {
    var protocol = IMM.protocol;
    var ui = deps.ui;
    var video = ui.video;
    var VERSION = protocol.VERSION;

    var pc = null;
    var offered = false;
    var trackAttached = false;
    var playingReported = false;
    var statsTimer = null;
    var graceTimer = null;
    var cancelGather = null;
    var prevStats = null;

    function clearMediaTimers() {
      if (statsTimer !== null) { root.clearInterval(statsTimer); statsTimer = null; }
      if (graceTimer !== null) { root.clearTimeout(graceTimer); graceTimer = null; }
      if (cancelGather) { cancelGather(); cancelGather = null; }
    }

    // Idempotent: drops peer, video, timers and listeners of the session.
    function teardown() {
      clearMediaTimers();
      if (pc) {
        pc.removeEventListener('track', onTrack);
        pc.removeEventListener('iceconnectionstatechange', onIceChange);
        try { pc.close(); } catch (e) { /* already closed */ }
      }
      pc = null;
      offered = false;
      trackAttached = false;
      playingReported = false;
      prevStats = null;
      if (video) { video.srcObject = null; }
      ui.setFullscreen(false);
      ui.showPlay(false);
      ui.setStats('');
    }

    // Local media failure: tells the Mac with an enumerated code and lets the model decide (retry with backoff).
    function localFail(code) {
      var sid = deps.sessionId();
      if (!pc && !offered) { return; }
      if (sid) { deps.send({ v: VERSION, type: 'stop', sessionId: sid, reason: code }); }
      deps.dispatch({ type: 'stop', reason: code });
    }

    function waitIceComplete() {
      return new root.Promise(function (resolve, reject) {
        var done = false;
        var timer = null;
        function cleanup() {
          done = true;
          pc.removeEventListener('icegatheringstatechange', check);
          if (timer !== null) { root.clearTimeout(timer); timer = null; }
        }
        function check() {
          if (!done && pc.iceGatheringState === 'complete') { cleanup(); resolve(); return true; }
          return false;
        }
        cancelGather = function () {
          if (done) { return; }
          cleanup();
          reject(new Error('cancelado'));
        };
        if (check()) { return; }
        pc.addEventListener('icegatheringstatechange', check);
        if (check()) { return; }
        timer = root.setTimeout(function () {
          if (done) { return; }
          cleanup();
          var e = new Error('timeout do ICE gathering');
          e.code = 'ICE_FAILED';
          reject(e);
        }, ICE_GATHER_TIMEOUT_MS);
      });
    }

    function tryPlay() {
      var p;
      try { p = video.play(); } catch (e) { ui.showPlay(true); ui.setStatus(PLAY_HINT); return; }
      if (p && typeof p.then === 'function') {
        p.then(function () { ui.showPlay(false); }, function () {
          ui.showPlay(true);
          ui.setStatus(PLAY_HINT);
        });
      }
    }

    function buildSample(report) {
      var inbound = null;
      var codecs = {};
      report.forEach(function (st) {
        if (!st) { return; }
        if (st.type === 'inbound-rtp' && (st.kind === 'video' || st.mediaType === 'video')) { inbound = st; }
        else if (st.type === 'codec') { codecs[st.id] = st.mimeType; }
      });
      var frames = inbound ? numOrNull(inbound.framesDecoded) : null;
      var bytes = inbound ? numOrNull(inbound.bytesReceived) : null;
      var t = inbound ? numOrNull(inbound.timestamp) : null;
      var fps = null;
      if (prevStats && t !== null && prevStats.t !== null && frames !== null && prevStats.frames !== null) {
        var dt = (t - prevStats.t) / 1000;
        var df = frames - prevStats.frames;
        if (dt > 0 && df >= 0) { fps = df / dt; }
      }
      prevStats = { t: t, frames: frames };
      var codec = inbound && typeof codecs[inbound.codecId] === 'string' ? codecs[inbound.codecId].slice(0, 64) : null;
      return {
        timestampMs: Date.now(),
        videoWidth: video.videoWidth || 0,
        videoHeight: video.videoHeight || 0,
        framesDecoded: frames,
        framesDropped: inbound ? numOrNull(inbound.framesDropped) : null,
        bytesReceived: bytes,
        packetsLost: inbound ? numOrNull(inbound.packetsLost) : null,
        fps: fps,
        currentTime: numOrNull(video.currentTime) === null ? 0 : video.currentTime,
        codec: codec,
        iceState: String(pc ? pc.iceConnectionState : 'closed').slice(0, 32)
      };
    }

    function collectStats() {
      var current = pc;
      if (!current || typeof current.getStats !== 'function') { return; }
      current.getStats().then(function (report) {
        var sid = deps.sessionId();
        if (pc !== current || !sid) { return; }
        var sample = buildSample(report);
        deps.send({ v: VERSION, type: 'stats', sessionId: sid, sample: sample });
        ui.setSample(sample);
        ui.setStats('Vídeo ' + sample.videoWidth + '×' + sample.videoHeight + ' | fps ' +
          (sample.fps === null ? 'n/d' : sample.fps.toFixed(1)) + ' | codec ' + (sample.codec || 'n/d') + ' | ICE ' + sample.iceState);
      }, function () { /* getStats failed: the functional proof is still the visible video */ });
    }

    function maybeReportPlaying() {
      var sid = deps.sessionId();
      if (!pc || !trackAttached || playingReported || !sid) { return; }
      if (!(video.videoWidth > 0 && video.videoHeight > 0) || video.paused) { return; }
      playingReported = true;
      deps.dispatch({ type: 'playing' });
      ui.showPlay(false);
      ui.setStatus('Reproduzindo.');
      ui.setFullscreen(true);
      deps.send({ v: VERSION, type: 'playing', sessionId: sid, width: video.videoWidth, height: video.videoHeight });
      if (typeof pc.getStats === 'function') { statsTimer = root.setInterval(collectStats, STATS_INTERVAL_MS); }
    }

    function onTrack(ev) {
      if (trackAttached || !ev || !ev.track || ev.track.kind !== 'video') { return; }
      trackAttached = true;
      var stream = ev.streams && ev.streams[0] ? ev.streams[0] : new root.MediaStream([ev.track]);
      video.setAttribute('autoplay', '');
      video.setAttribute('muted', '');
      video.setAttribute('playsinline', '');
      video.setAttribute('webkit-playsinline', '');
      video.muted = true;
      video.srcObject = stream;
      ui.setStatus('Vídeo recebido. Iniciando reprodução…');
      tryPlay();
    }

    function onIceChange() {
      if (!pc) { return; }
      var s = pc.iceConnectionState;
      if (s === 'failed') {
        localFail('ICE_FAILED');
      } else if (s === 'disconnected') {
        if (graceTimer === null) {
          graceTimer = root.setTimeout(function () { graceTimer = null; localFail('CONNECTION_LOST'); }, DISCONNECT_GRACE_MS);
        }
      } else if (graceTimer !== null) {
        root.clearTimeout(graceTimer);
        graceTimer = null;
      }
    }

    function onOffer(m) {
      var sid = deps.sessionId();
      if (!sid || m.sessionId !== sid || offered) { return; }
      if (typeof m.sdp !== 'string' || m.sdp.length === 0) { return; }
      offered = true;
      var Peer = root.RTCPeerConnection;
      var current = new Peer({ iceServers: [] });
      pc = current;
      pc.addEventListener('track', onTrack);
      pc.addEventListener('iceconnectionstatechange', onIceChange);
      ui.setStatus('Negociando vídeo…');
      var init = { type: 'offer', sdp: m.sdp };
      var desc = typeof root.RTCSessionDescription === 'function' ? new root.RTCSessionDescription(init) : init;
      current.setRemoteDescription(desc).then(function () {
        return current.createAnswer();
      }).then(function (answer) {
        return current.setLocalDescription(answer);
      }).then(function () {
        return waitIceComplete();
      }).then(function () {
        if (pc !== current) { return; }
        deps.send({ v: VERSION, type: 'answer', sessionId: sid, sdp: current.localDescription.sdp });
      }).then(null, function (e) {
        if (pc !== current) { return; }
        localFail(e && e.code === 'ICE_FAILED' ? 'ICE_FAILED' : 'SDP_FAILED');
      });
    }

    ui.onPlay(tryPlay);
    ui.onVideo(['playing', 'loadedmetadata', 'resize'], maybeReportPlaying);

    return { onOffer: onOffer, teardown: teardown };
  }

  IMM.media = { create: create };
})(typeof window !== 'undefined' ? window : this);
