// R-M4b guards for connection.js (bug-hunter). Each test pins a property that holds today.
load('Resources/receiver/js/connection.js');
var C = IMM.connection;
function run(m, evs) { var fx = [], i, r; for (i = 0; i < evs.length; i++) { r = C.reduce(m, evs[i]); m = r.model; fx = fx.concat(r.effects); } return { m: m, fx: fx }; }
function kinds(fx) { var o = [], i; for (i = 0; i < fx.length; i++) { o.push(fx[i].type); } return o; }
function resumed() { return run(C.initial(), [{ type: 'start', hasCredential: true }]).m; }

test('rm4b: hidden parks the retry; a stale retry-timer does not reconnect', function () {
  var r = run(resumed(), [{ type: 'playing' }, { type: 'hidden' }, { type: 'retry-timer' }]);
  eq(r.m.state, 'RETRY'); eq(kinds(r.fx).indexOf('connect'), -1);
});

test('rm4b: PAUSED ignores visible, hidden, retry-timer, retry-now and socket-closed', function () {
  var paused = run(resumed(), [{ type: 'user-disconnect' }]).m;
  var r = run(paused, [{ type: 'visible' }, { type: 'hidden' }, { type: 'retry-timer' }, { type: 'retry-now' }, { type: 'socket-closed' }]);
  eq(r.m.state, 'PAUSED'); eq(r.fx, []);
});

test('rm4b: REPLACED stops without retry and a late retry-timer is ignored', function () {
  var r = run(resumed(), [{ type: 'playing' }, { type: 'stop', reason: 'REPLACED' }, { type: 'retry-timer' }]);
  eq(r.m.state, 'PAUSED'); eq(kinds(r.fx).indexOf('connect'), -1);
});

test('rm4b: retry-timer in STREAMING is ignored', function () {
  var r = run(resumed(), [{ type: 'playing' }, { type: 'retry-timer' }]);
  eq(r.m.state, 'STREAMING'); eq(r.fx, []);
});

test('rm4b: BUSY retries every 30 s, never growing', function () {
  var m = run(resumed(), [{ type: 'server-error', code: 'BUSY' }]).m, i, ms = [];
  for (i = 0; i < 3; i++) { var x = run(m, [{ type: 'retry-timer' }, { type: 'server-error', code: 'BUSY' }]); m = x.m; ms.push(m.retryInMs); }
  eq(ms, [30000, 30000, 30000]);
});

test('rm4b: DEVICE_REVOKED clears the credential and returns to PAIR', function () {
  var r = run(resumed(), [{ type: 'server-error', code: 'DEVICE_REVOKED' }]);
  eq(r.m.state, 'PAIR'); eq(r.m.hasCredential, false); ok(kinds(r.fx).indexOf('clear-credential') >= 0);
});

// ---- F-RM4: fixes for R-M4b D1, D2, M2 (reproductions that failed before) ----

function paired() { return run(C.initial(), [{ type: 'start', hasCredential: false }, { type: 'pair-submit' }]).m; }

test('rm4b D1: a drop in CONNECTING with mode pair returns to PAIR and never reconnects with an empty PIN', function () {
  var r = run(paired(), [{ type: 'socket-closed' }, { type: 'retry-timer' }]);
  eq(r.m.state, 'PAIR'); eq(r.m.reason, 'CONNECTION_LOST');
  eq(kinds(r.fx).indexOf('schedule-retry'), -1);
  eq(kinds(r.fx).indexOf('connect'), -1, 'no new connect');
});

test('rm4b D1: hidden then visible in CONNECTING with mode pair does not reconnect', function () {
  var r = run(paired(), [{ type: 'hidden' }, { type: 'visible' }]);
  eq(r.m.state, 'PAIR');
  eq(kinds(r.fx).indexOf('connect'), -1);
});

test('rm4b D1: without credential (store.save failed) a drop while STREAMING goes to PAIR, not RETRY', function () {
  var m = { state: 'STREAMING', attempt: 0, retryInMs: null, reason: null, hasCredential: false, mode: 'pair' }; // credential received, then save failed
  var x = run(m, [{ type: 'socket-closed' }]);
  eq(x.m.state, 'PAIR');
  eq(kinds(x.fx).indexOf('schedule-retry'), -1);
});

test('rm4b D1: in resume mode a drop in CONNECTING is still a RETRY', function () {
  var r = run(resumed(), [{ type: 'socket-closed' }]);
  eq(r.m.state, 'RETRY'); ok(kinds(r.fx).indexOf('schedule-retry') >= 0);
});

test('rm4b D2: accept-then-drop flapping grows the backoff', function () {
  var m = resumed(), i, ms = [], x;
  for (i = 0; i < 4; i++) {
    x = run(m, [{ type: 'playing' }, { type: 'socket-closed' }]);
    m = x.m; ms.push(m.retryInMs);
    m = run(m, [{ type: 'retry-timer' }]).m;
  }
  eq(ms, [1000, 2000, 4000, 8000]);
});

test('rm4b D2: `stable` after STREAMING resets the backoff; outside STREAMING it is ignored', function () {
  var m = run(resumed(), [{ type: 'socket-closed' }, { type: 'retry-timer' }]).m; // attempt 1
  eq(m.attempt, 1);
  eq(run(m, [{ type: 'stable' }]).m.attempt, 1, 'CONNECTING ignores stable');
  var x = run(m, [{ type: 'playing' }, { type: 'stable' }, { type: 'socket-closed' }]);
  eq(x.m.retryInMs, 1000);
});

test('rm4b M2: user-disconnect in AWAITING_APPROVAL cancels the wait and closes the socket', function () {
  var r = run(paired(), [{ type: 'pair-pending' }, { type: 'user-disconnect' }]);
  eq(r.m.state, 'PAUSED');
  ok(kinds(r.fx).indexOf('close') >= 0);
});

test('rm4b: eventFor paired carries the remember-limit flag', function () {
  eq(C.eventFor({ type: 'paired', rememberLimit: true }), { type: 'paired', rememberLimit: true });
  eq(C.eventFor({ type: 'paired' }), { type: 'paired' });
  var m = run(paired(), [{ type: 'paired', rememberLimit: true }]).m;
  eq(m.rememberLimit, true);
});
