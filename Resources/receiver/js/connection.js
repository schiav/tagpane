// Pure connection state machine for the receiver (plan §3.3, §3.7). ES5, no DOM, no timers, no I/O:
// reduce(model, event) -> { model, effects }. The caller (main.js) performs the effects
// (open socket, schedule timer, clear storage) and feeds results back as events.
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  // States: BOOT -> PAIR | CONNECTING -> (AWAITING_APPROVAL) -> STREAMING; failures -> RETRY | BUSY;
  // user disconnect or REPLACED -> PAUSED; incompatible client -> FATAL.
  var BACKOFF_MS = [1000, 2000, 4000, 8000, 15000, 30000];
  var BUSY_RETRY_MS = 30000;
  // STREAMING must hold this long before the reconnection backoff is reset.
  var STABLE_MS = 10000;

  // Server codes that mean "this device is not (or no longer) paired".
  var UNPAIRED = { DEVICE_REVOKED: true, DEVICE_UNKNOWN: true };
  // Retrying can never help.
  var FATAL = { UNSUPPORTED_CLIENT: true, TLS_REQUIRED: true };
  // The user (or another session of this device) ended it: do not reconnect on our own.
  var STOPPED = { REPLACED: true, USER_STOP: true };
  // Back to the pairing screen, credential untouched.
  var PAIR_AGAIN = { USER_REJECTED: true, TIMEOUT: true, BAD_MESSAGE: true };

  function backoffMs(attempt) {
    var i = attempt < 1 ? 0 : attempt - 1;
    return BACKOFF_MS[i >= BACKOFF_MS.length ? BACKOFF_MS.length - 1 : i];
  }

  function make(model, changes) {
    var out = {}, k;
    for (k in model) { if (Object.prototype.hasOwnProperty.call(model, k)) { out[k] = model[k]; } }
    for (k in changes) { if (Object.prototype.hasOwnProperty.call(changes, k)) { out[k] = changes[k]; } }
    return out;
  }

  function initial() {
    return { state: 'BOOT', attempt: 0, retryInMs: null, reason: null, hasCredential: false };
  }

  function result(model, effects) { return { model: model, effects: effects || [] }; }

  function connectMode(model) { return model.hasCredential ? 'resume' : 'pair'; }

  // Without a credential the only way back in is a fresh pairing: the PIN was consumed by the first
  // attempt, so an automatic retry would send an empty `pair-request`. Go back to PAIR instead (R-M4b D1).
  function toRetry(model, reason) {
    if (!model.hasCredential) { return toPair(model, reason, false); }
    var attempt = model.attempt + 1, ms = backoffMs(attempt);
    return result(make(model, { state: 'RETRY', attempt: attempt, retryInMs: ms, reason: reason }),
      [{ type: 'schedule-retry', ms: ms }]);
  }

  function toPair(model, reason, clear) {
    var effects = [{ type: 'cancel-retry' }];
    if (clear) { effects.push({ type: 'clear-credential' }); }
    effects.push({ type: 'close' });
    return result(make(model, {
      state: 'PAIR', attempt: 0, retryInMs: null, reason: reason,
      hasCredential: clear ? false : model.hasCredential
    }), effects);
  }

  function connecting(model, effectsBefore) {
    var effects = (effectsBefore || []).concat([{ type: 'connect', mode: connectMode(model) }]);
    return result(make(model, { state: 'CONNECTING', retryInMs: null, mode: connectMode(model) }), effects);
  }

  // Handles both `error {code}` and `stop {reason}` from the host: same policy.
  function fail(model, code) {
    var s = model.state;
    if (s === 'PAUSED' || s === 'FATAL' || s === 'PAIR' || s === 'BOOT') { return result(model); }
    // P32: this page is older than the host's receiver. Stop for good; the shell reloads once or asks the user.
    if (code === 'RECEIVER_OUTDATED') {
      return result(make(model, { state: 'FATAL', retryInMs: null, reason: code }),
        [{ type: 'cancel-retry' }, { type: 'close' }, { type: 'receiver-outdated' }]);
    }
    // BUSY while pairing: the PIN was consumed, so waiting and retrying would send an empty `pair-request`. Back to PAIR (R-M5 I1).
    if (code === 'BUSY' && !model.hasCredential && model.mode === 'pair') { return toPair(model, code, false); }
    if (code === 'BUSY') {
      return result(make(model, { state: 'BUSY', retryInMs: BUSY_RETRY_MS, reason: code }),
        [{ type: 'close' }, { type: 'schedule-retry', ms: BUSY_RETRY_MS }]);
    }
    if (UNPAIRED[code] === true) { return toPair(model, code, true); }
    if (code === 'AUTH_FAILED') { return toPair(model, code, model.mode === 'resume'); }
    if (PAIR_AGAIN[code] === true) { return toPair(model, code, false); }
    if (FATAL[code] === true) {
      return result(make(model, { state: 'FATAL', retryInMs: null, reason: code }), [{ type: 'cancel-retry' }, { type: 'close' }]);
    }
    if (STOPPED[code] === true) {
      return result(make(model, { state: 'PAUSED', attempt: 0, retryInMs: null, reason: code }),
        [{ type: 'cancel-retry' }, { type: 'close' }]);
    }
    // HOST_SLEEP, NETWORK_CHANGED, DISPLAY_FAILED, CONNECTION_LOST, RATE_LIMITED, unknown codes, ...
    var r = toRetry(model, typeof code === 'string' && code ? code : 'UNKNOWN');
    if (r.model.state === 'RETRY') { r.effects.unshift({ type: 'close' }); }
    return r;
  }

  function reduce(model, event) {
    var s = model.state, t = event && event.type;

    switch (t) {
      case 'start':
        if (s !== 'BOOT') { return result(model); }
        model = make(model, { hasCredential: event.hasCredential === true });
        if (!model.hasCredential) { return result(make(model, { state: 'PAIR' })); }
        return connecting(make(model, { mode: 'resume' }));

      case 'pair-submit':
        if (s !== 'PAIR') { return result(model); }
        return connecting(make(model, { attempt: 0, reason: null, mode: 'pair', rememberLimit: false }));

      case 'pair-pending':
        if (s !== 'CONNECTING') { return result(model); }
        return result(make(model, { state: 'AWAITING_APPROVAL' }));

      case 'paired':
        if (s !== 'CONNECTING' && s !== 'AWAITING_APPROVAL') { return result(model); }
        return result(make(model, { state: 'CONNECTING', rememberLimit: event.rememberLimit === true }));

      case 'credential':
        if (s !== 'CONNECTING' && s !== 'AWAITING_APPROVAL' && s !== 'STREAMING') { return result(model); }
        return result(make(model, { hasCredential: true }), [{ type: 'save-credential' }]);

      case 'playing':
        if (s !== 'CONNECTING' && s !== 'STREAMING') { return result(model); }
        // `attempt` is NOT reset here: a host that accepts and drops at once would be hit every second (R-M4b D2).
        return result(make(model, { state: 'STREAMING', retryInMs: null, reason: null }));

      case 'stable':
        // STREAMING held for STABLE_MS (the caller owns the timer): now the backoff starts over.
        if (s !== 'STREAMING') { return result(model); }
        return result(make(model, { attempt: 0 }));

      case 'socket-closed':
        if (s === 'AWAITING_APPROVAL') { return toPair(model, 'CONNECTION_LOST', false); }
        if (s === 'CONNECTING' || s === 'STREAMING') { return toRetry(model, 'CONNECTION_LOST'); }
        return result(model); // RETRY/BUSY already scheduled; PAUSED/PAIR/FATAL must stay put

      case 'server-error':
        return fail(model, event.code);

      case 'stop':
        return fail(model, event.reason);

      case 'retry-timer':
        if (s !== 'RETRY' && s !== 'BUSY') { return result(model); }
        if (model.retryInMs === null) { return result(model); } // parked by 'hidden': wait for 'visible'
        return connecting(model);

      case 'retry-now':
      case 'visible':
        if (s !== 'RETRY' && s !== 'BUSY') { return result(model); }
        return connecting(model.retryInMs === null ? make(model, { attempt: 0 }) : model, [{ type: 'cancel-retry' }]);

      case 'hidden':
        if (s === 'AWAITING_APPROVAL') {
          return result(make(model, { state: 'PAIR', attempt: 0, retryInMs: null, reason: 'CONNECTION_LOST' }),
            [{ type: 'cancel-retry' }, { type: 'send-stop' }, { type: 'close' }]);
        }
        if ((s === 'CONNECTING' || s === 'STREAMING') && !model.hasCredential) {
          return result(make(model, { state: 'PAIR', attempt: 0, retryInMs: null, reason: 'CONNECTION_LOST' }),
            [{ type: 'cancel-retry' }, { type: 'send-stop' }, { type: 'close' }]);
        }
        if (s === 'CONNECTING' || s === 'STREAMING' || s === 'RETRY' || s === 'BUSY') {
          return result(make(model, { state: 'RETRY', attempt: 0, retryInMs: null, reason: 'HIDDEN' }),
            [{ type: 'cancel-retry' }, { type: 'send-stop' }, { type: 'close' }]);
        }
        return result(model);

      case 'user-disconnect':
        if (s === 'PAUSED' || s === 'PAIR' || s === 'BOOT' || s === 'FATAL') { return result(model); }
        return result(make(model, { state: 'PAUSED', attempt: 0, retryInMs: null, reason: 'USER_STOP' }),
          [{ type: 'cancel-retry' }, { type: 'send-stop' }, { type: 'close' }]);

      case 'user-connect':
        if (s !== 'PAUSED') { return result(model); }
        if (!model.hasCredential) { return result(make(model, { state: 'PAIR', attempt: 0, reason: null })); }
        return connecting(make(model, { attempt: 0, reason: null, mode: 'resume' }));

      default:
        return result(model);
    }
  }

  // Data for the UI: "attempt 3 · next in 8 s".
  function describe(model) {
    return {
      state: model.state,
      attempt: model.attempt,
      nextInSeconds: model.retryInMs === null ? null : Math.ceil(model.retryInMs / 1000),
      reason: model.reason
    };
  }

  // Maps a parsed host message to a reducer event (null = not a connection event, e.g. `offer`).
  // The credential event deliberately carries no secret: the caller hands it to storage directly.
  function eventFor(msg) {
    if (!msg || typeof msg !== 'object' || typeof msg.type !== 'string') { return null; }
    switch (msg.type) {
      case 'pair-pending': return { type: 'pair-pending' };
      case 'paired': return msg.rememberLimit === true ? { type: 'paired', rememberLimit: true } : { type: 'paired' };
      case 'credential': return { type: 'credential' };
      case 'error': return { type: 'server-error', code: typeof msg.code === 'string' && msg.code ? msg.code : 'UNKNOWN' };
      case 'stop': return { type: 'stop', reason: msg.reason };
      default: return null;
    }
  }

  IMM.connection = {
    eventFor: eventFor,
    BACKOFF_MS: BACKOFF_MS,
    BUSY_RETRY_MS: BUSY_RETRY_MS,
    STABLE_MS: STABLE_MS,
    backoffMs: backoffMs,
    initial: initial,
    reduce: reduce,
    describe: describe
  };
})(typeof window !== 'undefined' ? window : this);
