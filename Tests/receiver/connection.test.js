// Tests for Resources/receiver/js/connection.js (pure state machine). ES5 only.
var C = IMM.connection;

function run(model, events) {
  var i, r, effects = [];
  for (i = 0; i < events.length; i++) {
    r = C.reduce(model, events[i]);
    model = r.model;
    effects = effects.concat(r.effects);
  }
  return { model: model, effects: effects };
}
function types(effects) { var o = [], i; for (i = 0; i < effects.length; i++) { o.push(effects[i].type); } return o; }
function has(effects, t) { return types(effects).indexOf(t) >= 0; }
function started(hasCred) { return run(C.initial(), [{ type: 'start', hasCredential: hasCred }]); }
function streaming() { return run(started(true).model, [{ type: 'paired' }, { type: 'playing' }]).model; }
function awaiting() { return run(started(false).model, [{ type: 'pair-submit' }, { type: 'pair-pending' }]).model; }

test('backoff table is 1,2,4,8,15,30 s then capped', function () {
  var got = [], i;
  for (i = 1; i <= 8; i++) { got.push(C.backoffMs(i)); }
  eq(got, [1000, 2000, 4000, 8000, 15000, 30000, 30000, 30000]);
});

test('initial state is BOOT', function () { eq(C.initial().state, 'BOOT'); });

test('start without credential -> PAIR, no connect', function () {
  var r = started(false);
  eq(r.model.state, 'PAIR'); eq(types(r.effects), []);
});

test('start with credential -> CONNECTING with resume connect', function () {
  var r = started(true);
  eq(r.model.state, 'CONNECTING'); eq(r.effects, [{ type: 'connect', mode: 'resume' }]);
});

test('pair-submit in PAIR -> CONNECTING with pair connect', function () {
  var r = run(started(false).model, [{ type: 'pair-submit' }]);
  eq(r.model.state, 'CONNECTING'); eq(r.effects, [{ type: 'connect', mode: 'pair' }]);
});

test('pair-pending -> AWAITING_APPROVAL; paired -> CONNECTING; playing -> STREAMING', function () {
  var m = awaiting();
  eq(m.state, 'AWAITING_APPROVAL');
  m = run(m, [{ type: 'paired' }]).model; eq(m.state, 'CONNECTING');
  m = run(m, [{ type: 'playing' }]).model; eq(m.state, 'STREAMING');
});

test('credential event saves it and marks credential present', function () {
  var r = run(started(false).model, [{ type: 'pair-submit' }, { type: 'credential' }]);
  eq(types(r.effects), ['connect', 'save-credential']);
  eq(r.model.hasCredential, true);
});

test('unexpected close while CONNECTING -> RETRY with 1 s, then 2 s', function () {
  var r = run(started(true).model, [{ type: 'socket-closed' }]);
  eq(r.model.state, 'RETRY'); eq(r.model.attempt, 1); eq(r.model.retryInMs, 1000);
  eq(r.effects[r.effects.length - 1], { type: 'schedule-retry', ms: 1000 });
  r = run(r.model, [{ type: 'retry-timer' }, { type: 'socket-closed' }]);
  eq(r.model.attempt, 2); eq(r.model.retryInMs, 2000);
});

test('backoff walks the table across consecutive failures and caps at 30 s', function () {
  var m = started(true).model, got = [], i, r;
  for (i = 0; i < 8; i++) {
    r = run(m, [{ type: 'socket-closed' }]); got.push(r.model.retryInMs);
    m = run(r.model, [{ type: 'retry-timer' }]).model;
  }
  eq(got, [1000, 2000, 4000, 8000, 15000, 30000, 30000, 30000]);
});

test('retry-timer in RETRY -> CONNECTING with resume connect', function () {
  var m = run(started(true).model, [{ type: 'socket-closed' }]).model;
  var r = run(m, [{ type: 'retry-timer' }]);
  eq(r.model.state, 'CONNECTING'); eq(r.effects, [{ type: 'connect', mode: 'resume' }]);
});

// F-RM4 (R-M4b D2): `playing` alone no longer resets the backoff; `stable` (10 s in STREAMING) does.
test('stable (after playing) resets the attempt counter', function () {
  var m = run(started(true).model, [{ type: 'socket-closed' }, { type: 'retry-timer' }, { type: 'paired' }, { type: 'playing' }]).model;
  eq(m.state, 'STREAMING'); eq(m.attempt, 1);
  m = run(m, [{ type: 'stable' }]).model; eq(m.attempt, 0);
  m = run(m, [{ type: 'socket-closed' }]).model; eq(m.retryInMs, 1000);
});

test('STREAMING drop -> RETRY', function () {
  eq(run(streaming(), [{ type: 'socket-closed' }]).model.state, 'RETRY');
});

test('visible while RETRY retries immediately and cancels the timer', function () {
  var m = run(started(true).model, [{ type: 'socket-closed' }]).model;
  var r = run(m, [{ type: 'visible' }]);
  eq(r.model.state, 'CONNECTING'); eq(types(r.effects), ['cancel-retry', 'connect']);
});

test('visible while STREAMING does nothing', function () {
  var r = run(streaming(), [{ type: 'visible' }]);
  eq(r.model.state, 'STREAMING'); eq(r.effects, []);
});

test('retry-now (Tentar agora) works from RETRY and BUSY', function () {
  var m = run(started(true).model, [{ type: 'socket-closed' }]).model;
  eq(run(m, [{ type: 'retry-now' }]).model.state, 'CONNECTING');
  m = run(started(true).model, [{ type: 'server-error', code: 'BUSY' }]).model;
  eq(run(m, [{ type: 'retry-now' }]).model.state, 'CONNECTING');
});

test('user-disconnect -> PAUSED, sends stop, closes, no retry; later events are ignored', function () {
  var r = run(streaming(), [{ type: 'user-disconnect' }]);
  eq(r.model.state, 'PAUSED'); eq(types(r.effects), ['cancel-retry', 'send-stop', 'close']);
  r = run(r.model, [{ type: 'socket-closed' }, { type: 'retry-timer' }, { type: 'visible' }]);
  eq(r.model.state, 'PAUSED'); eq(r.effects, []);
});

test('user-connect from PAUSED -> CONNECTING with fresh attempts; without credential -> PAIR', function () {
  var m = run(streaming(), [{ type: 'user-disconnect' }]).model;
  var r = run(m, [{ type: 'user-connect' }]);
  eq(r.model.state, 'CONNECTING'); eq(r.model.attempt, 0); eq(r.effects, [{ type: 'connect', mode: 'resume' }]);
  eq(run({ state: 'PAUSED', attempt: 0, hasCredential: false }, [{ type: 'user-connect' }]).model.state, 'PAIR');
});

test('BUSY -> BUSY state, retry every 30 s, no backoff growth', function () {
  var m = started(true).model, i, r;
  for (i = 0; i < 3; i++) {
    r = run(m, [{ type: 'server-error', code: 'BUSY' }]);
    eq(r.model.state, 'BUSY'); eq(r.model.retryInMs, 30000);
    eq(r.effects[r.effects.length - 1], { type: 'schedule-retry', ms: 30000 });
    m = run(r.model, [{ type: 'socket-closed' }, { type: 'retry-timer' }]).model;
    eq(m.state, 'CONNECTING');
  }
  eq(m.attempt, 0);
});

test('DEVICE_REVOKED and DEVICE_UNKNOWN clear the credential and go to PAIR without retry', function () {
  var codes = ['DEVICE_REVOKED', 'DEVICE_UNKNOWN'], i, r;
  for (i = 0; i < codes.length; i++) {
    r = run(started(true).model, [{ type: 'server-error', code: codes[i] }, { type: 'socket-closed' }]);
    eq(r.model.state, 'PAIR'); eq(r.model.hasCredential, false); eq(r.model.reason, codes[i]);
    ok(has(r.effects, 'clear-credential'), 'clear-credential');
    ok(!has(r.effects, 'schedule-retry'), 'no retry');
  }
});

test('stop with DEVICE_REVOKED (active session revoked) also clears the credential', function () {
  var r = run(streaming(), [{ type: 'stop', reason: 'DEVICE_REVOKED' }]);
  eq(r.model.state, 'PAIR'); ok(has(r.effects, 'clear-credential'));
});

test('AUTH_FAILED on resume clears the credential; on first pairing it just returns to PAIR', function () {
  var r = run(started(true).model, [{ type: 'server-error', code: 'AUTH_FAILED' }]);
  eq(r.model.state, 'PAIR'); ok(has(r.effects, 'clear-credential'));
  r = run(started(false).model, [{ type: 'pair-submit' }, { type: 'server-error', code: 'AUTH_FAILED' }]);
  eq(r.model.state, 'PAIR'); ok(!has(r.effects, 'clear-credential'));
});

test('USER_REJECTED while pairing returns to PAIR with the reason', function () {
  var r = run(awaiting(), [{ type: 'server-error', code: 'USER_REJECTED' }]);
  eq(r.model.state, 'PAIR'); eq(r.model.reason, 'USER_REJECTED');
});

test('HOST_SLEEP, NETWORK_CHANGED, DISPLAY_FAILED, CONNECTION_LOST, PERMISSION_REQUIRED -> RETRY keeping the reason', function () {
  var codes = ['HOST_SLEEP', 'NETWORK_CHANGED', 'DISPLAY_FAILED', 'CONNECTION_LOST', 'PERMISSION_REQUIRED'], i, r;
  for (i = 0; i < codes.length; i++) {
    r = run(streaming(), [{ type: 'stop', reason: codes[i] }]);
    eq(r.model.state, 'RETRY'); eq(r.model.reason, codes[i]);
    ok(has(r.effects, 'schedule-retry'));
  }
});

test('REPLACED and USER_STOP -> PAUSED (no ping-pong takeover; respects Mac-side stop)', function () {
  eq(run(streaming(), [{ type: 'stop', reason: 'REPLACED' }]).model.state, 'PAUSED');
  eq(run(streaming(), [{ type: 'stop', reason: 'USER_STOP' }]).model.state, 'PAUSED');
});

test('UNSUPPORTED_CLIENT / TLS_REQUIRED are FATAL and never retry', function () {
  var r = run(started(true).model, [{ type: 'server-error', code: 'UNSUPPORTED_CLIENT' }, { type: 'retry-timer' }, { type: 'visible' }]);
  eq(r.model.state, 'FATAL');
  eq(run(started(true).model, [{ type: 'server-error', code: 'TLS_REQUIRED' }]).model.state, 'FATAL');
});

test('RECEIVER_OUTDATED -> FATAL with a receiver-outdated effect, no retry (P32)', function () {
  var r = run(started(true).model, [{ type: 'server-error', code: 'RECEIVER_OUTDATED' }]);
  eq(r.model.state, 'FATAL'); eq(r.model.reason, 'RECEIVER_OUTDATED');
  ok(has(r.effects, 'receiver-outdated'), 'asks the shell to reload');
  ok(has(r.effects, 'close') && has(r.effects, 'cancel-retry'));
  var after = run(r.model, [{ type: 'socket-closed' }, { type: 'retry-timer' }, { type: 'visible' }]);
  eq(after.model.state, 'FATAL');
  ok(!has(after.effects, 'connect'), 'never reconnects with the stale page');
});

test('RECEIVER_OUTDATED while pairing (no credential) also stops, and does not touch the credential', function () {
  var r = run(started(false).model, [{ type: 'pair-submit' }, { type: 'server-error', code: 'RECEIVER_OUTDATED' }]);
  eq(r.model.state, 'FATAL');
  ok(!has(r.effects, 'clear-credential'));
});

test('unknown codes retry (fail safe) and never throw', function () {
  eq(run(streaming(), [{ type: 'server-error', code: 'WHATEVER' }]).model.state, 'RETRY');
  eq(run(streaming(), [{ type: 'server-error' }]).model.state, 'RETRY');
});

test('hidden (pagehide) sends stop + close and parks in RETRY without a timer; visible reconnects', function () {
  var r = run(streaming(), [{ type: 'hidden' }]);
  eq(r.model.state, 'RETRY'); eq(types(r.effects), ['cancel-retry', 'send-stop', 'close']); eq(r.model.retryInMs, null);
  r = run(r.model, [{ type: 'socket-closed' }]);
  eq(r.model.state, 'RETRY'); eq(r.effects, []);
  r = run(r.model, [{ type: 'visible' }]);
  eq(r.model.state, 'CONNECTING'); eq(r.model.attempt, 0);
});

test('hidden while awaiting approval returns to PAIR; hidden in PAUSED stays PAUSED', function () {
  eq(run(awaiting(), [{ type: 'hidden' }]).model.state, 'PAIR');
  eq(run(streaming(), [{ type: 'user-disconnect' }, { type: 'hidden' }]).model.state, 'PAUSED');
});

test('socket close while awaiting approval returns to PAIR', function () {
  eq(run(awaiting(), [{ type: 'socket-closed' }]).model.state, 'PAIR');
});

test('reduce is pure: input model is not mutated; unknown events are ignored', function () {
  var m = started(true).model, snap = JSON.stringify(m);
  C.reduce(m, { type: 'socket-closed' });
  eq(JSON.stringify(m), snap);
  var r = C.reduce(m, { type: 'nonsense' }); eq(r.model.state, m.state); eq(r.effects, []);
});

test('describe() gives UI data: attempt, seconds to next retry, reason', function () {
  var m = run(started(true).model, [{ type: 'socket-closed' }, { type: 'retry-timer' }, { type: 'socket-closed' }]).model;
  eq(C.describe(m), { state: 'RETRY', attempt: 2, nextInSeconds: 2, reason: 'CONNECTION_LOST' });
});

test('eventFor maps host messages to reducer events', function () {
  eq(C.eventFor({ type: 'pair-pending' }), { type: 'pair-pending' });
  eq(C.eventFor({ type: 'paired', sessionId: 'x' }), { type: 'paired' });
  eq(C.eventFor({ type: 'credential', deviceId: 'a', token: 'b' }), { type: 'credential' });
  eq(C.eventFor({ type: 'error', code: 'DEVICE_REVOKED', message: 'm' }), { type: 'server-error', code: 'DEVICE_REVOKED' });
  eq(C.eventFor({ type: 'stop', sessionId: 's', reason: 'REPLACED' }), { type: 'stop', reason: 'REPLACED' });
});

test('eventFor ignores offers, unknown types and junk; the credential event carries no secret', function () {
  eq(C.eventFor({ type: 'offer', sdp: 'v=0' }), null);
  eq(C.eventFor({ type: 'nope' }), null);
  eq(C.eventFor(null), null);
  eq(C.eventFor('x'), null);
  eq(C.eventFor({ type: 'error' }), { type: 'server-error', code: 'UNKNOWN' });
  ok(JSON.stringify(C.eventFor({ type: 'credential', deviceId: 'a', token: 'SECRET' })).indexOf('SECRET') < 0);
});
