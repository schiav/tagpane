// Receiver protocol constants and helpers (plan §2.4). ES5, no modules: registers in window.IMM.
// RECEIVER_VERSION lives here: the host reads it from the served js/protocol.js (P32).
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  // P32: version of this page. The host compares it with the one it serves and answers RECEIVER_OUTDATED
  // if it differs. 'dev' in the source; package_app.sh swaps it for a hash of the files in the .app copy.
  var RECEIVER_VERSION = 'dev';
  var PROTOCOL_VERSION = 1;
  var PIN_RE = /^[0-9]{6}$/;
  var SID_RE = /^[0-9a-f]{32}$/;

  function parseServerMessage(raw) {
    var obj;
    try { obj = JSON.parse(raw); } catch (e) { return null; }
    if (!obj || typeof obj !== 'object' || obj.v !== PROTOCOL_VERSION || typeof obj.type !== 'string') { return null; }
    return obj;
  }

  // Capabilities reported to the host (and shown in the diagnostics block).
  function detect() {
    var w = root;
    var rtc = typeof w.RTCPeerConnection === 'function';
    var videoProto = typeof w.HTMLVideoElement === 'function' ? w.HTMLVideoElement.prototype : null;
    return {
      userAgent: String((w.navigator && w.navigator.userAgent) || '').slice(0, 256),
      secureContext: typeof w.isSecureContext === 'boolean' ? w.isSecureContext : null,
      rtcPeerConnection: rtc,
      mediaStream: typeof w.MediaStream === 'function',
      videoSrcObject: !!videoProto && 'srcObject' in videoProto,
      promises: typeof w.Promise === 'function',
      getStats: rtc && typeof w.RTCPeerConnection.prototype.getStats === 'function',
      receiverVersion: RECEIVER_VERSION
    };
  }

  function missingFeatures(caps) {
    var out = [];
    if (!caps.rtcPeerConnection) { out.push('RTCPeerConnection'); }
    if (!caps.mediaStream) { out.push('MediaStream'); }
    if (!caps.videoSrcObject) { out.push('srcObject'); }
    if (!caps.promises) { out.push('Promise'); }
    return out;
  }

  IMM.protocol = {
    VERSION: PROTOCOL_VERSION,
    RECEIVER_VERSION: RECEIVER_VERSION,
    PIN_RE: PIN_RE,
    SID_RE: SID_RE,
    parseServerMessage: parseServerMessage,
    detect: detect,
    missingFeatures: missingFeatures
  };
})(typeof window !== 'undefined' ? window : this);
