// Tests for Resources/receiver/js/protocol.js (constants, message parsing, capability detection). ES5 only.
test('exposes the protocol version and a receiver version string', function () {
  eq(window.IMM.protocol.VERSION, 1);
  eq(typeof window.IMM.protocol.RECEIVER_VERSION, 'string');
  ok(/^[A-Za-z0-9._-]{1,64}$/.test(window.IMM.protocol.RECEIVER_VERSION), 'version has the shape the host accepts');
});

test('parseServerMessage accepts v1 objects with a string type', function () {
  var p = window.IMM.protocol;
  eq(p.parseServerMessage('{"v":1,"type":"offer"}').type, 'offer');
});

test('parseServerMessage rejects junk, other versions and missing type', function () {
  var p = window.IMM.protocol, bad = ['nope', '[]', 'null', '{"v":2,"type":"x"}', '{"v":1}', '{"v":1,"type":5}'], i;
  for (i = 0; i < bad.length; i++) { eq(p.parseServerMessage(bad[i]), null, bad[i]); }
});

test('PIN and session id patterns', function () {
  var p = window.IMM.protocol;
  ok(p.PIN_RE.test('012345'));
  ok(!p.PIN_RE.test('12345') && !p.PIN_RE.test('1234567') && !p.PIN_RE.test('12345a'));
  ok(p.SID_RE.test('0123456789abcdef0123456789abcdef'));
  ok(!p.SID_RE.test('0123456789ABCDEF0123456789abcdef'));
});

test('missingFeatures lists what the browser lacks', function () {
  var p = window.IMM.protocol;
  eq(p.missingFeatures({ rtcPeerConnection: true, mediaStream: true, videoSrcObject: true, promises: true }), []);
  eq(p.missingFeatures({ rtcPeerConnection: false, mediaStream: true, videoSrcObject: false, promises: false }),
    ['RTCPeerConnection', 'srcObject', 'Promise']);
});

test('detect reports the receiver version', function () {
  window.navigator = { userAgent: 'TestUA' };
  eq(window.IMM.protocol.detect().receiverVersion, window.IMM.protocol.RECEIVER_VERSION);
});
