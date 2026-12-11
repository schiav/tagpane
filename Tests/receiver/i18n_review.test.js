// R-I18N review (bug-hunter): checks that go through the real ui.js screens, not only the dictionary. ES5 only.
// Loads the real sources; nothing here is a copy of production logic.
load('Resources/receiver/js/protocol.js');
load('Resources/receiver/js/i18n.js');
load('Resources/receiver/js/ui.js');

var PT_WORDS = /(^|[^A-Za-z])(não|nao|para|você|voce|pareie|pareado|aguarde|conexão|conexao|mac em|tente|digite|toque|erro no|de novo|sozinho|rede do|este aparelho|o iPad|o Mac)([^A-Za-z]|$)/i;
var STATES = ['PAIR', 'AWAITING_APPROVAL', 'CONNECTING', 'RETRY', 'BUSY', 'PAUSED', 'FATAL', 'STREAMING'];
// Every reason code the host can send (SignalReason raw values in Sources/MonitorCore/Protocol.swift) plus odd inputs.
var REASONS = [null, '', 'UNKNOWN', 'lowercase', 'AUTH_FAILED', 'RATE_LIMITED', 'BUSY', 'USER_REJECTED', 'USER_STOP', 'TIMEOUT',
  'BAD_MESSAGE', 'INTERNAL_ERROR', 'SOURCE_GONE', 'CODEC_UNAVAILABLE', 'SDP_FAILED', 'ICE_FAILED', 'CONNECTION_LOST',
  'PLAYBACK_BLOCKED', 'DEVICE_UNKNOWN', 'DEVICE_REVOKED', 'REPLACED', 'HOST_SLEEP', 'NETWORK_CHANGED', 'RECEIVER_OUTDATED',
  'DISPLAY_FAILED', 'PERMISSION_REQUIRED', 'HELPER_EXITED', 'HIDDEN', 'SOME_FUTURE_CODE'];

function allScreens(lang) {
  IMM.i18n.setLocale(lang);
  var out = [], i, j, k, s, model, overrides = [{}, { revokedAck: true }, { paired: 'limit' }, { paired: 'savefail' }, { needsPlay: true }, { incompat: true }, { diag: true }, { lastSession: '1 min' }];
  for (i = 0; i < STATES.length; i++) {
    for (j = 0; j < REASONS.length; j++) {
      for (k = 0; k < overrides.length; k++) {
        model = { state: STATES[i], reason: REASONS[j], mode: 'pair', attempt: 2, rememberLimit: false };
        s = IMM.ui.screenFor(model, { attempt: 2, nextInSeconds: 30 }, overrides[k]);
        out.push({ where: STATES[i] + '/' + REASONS[j] + '/' + JSON.stringify(overrides[k]), s: s });
      }
    }
  }
  return out;
}

function texts(s) { return [s.cap, s.title, s.lead, s.attemptText, s.disconnectLabel, s.connectLabel]; }

test('i18n review: no screen leaks a raw dictionary key, "undefined" or "null" (both languages)', function () {
  var langs = ['en', 'pt-BR'], l, a, i, j, tx;
  for (l = 0; l < langs.length; l++) {
    a = allScreens(langs[l]);
    for (i = 0; i < a.length; i++) {
      tx = texts(a[i].s);
      for (j = 0; j < tx.length; j++) {
        if (tx[j] === null || tx[j] === undefined) { continue; }
        ok(!/^[a-z]+\.[A-Za-z.]+$/.test(tx[j]), langs[l] + ' ' + a[i].where + ' leaks key ' + tx[j]);
        ok(!/undefined|null|\{[A-Za-z0-9_]+\}/.test(tx[j]), langs[l] + ' ' + a[i].where + ' bad text: ' + tx[j]);
      }
    }
  }
});

test('i18n review: in English no screen text contains Portuguese', function () {
  var a = allScreens('en'), i, j, tx;
  for (i = 0; i < a.length; i++) {
    tx = texts(a[i].s);
    for (j = 0; j < tx.length; j++) {
      if (typeof tx[j] !== 'string') { continue; }
      ok(!/[ãõçáéíóúâêô]/i.test(tx[j]), a[i].where + ' has a Portuguese accent: ' + tx[j]);
      ok(!PT_WORDS.test(tx[j]), a[i].where + ' has Portuguese words: ' + tx[j]);
    }
  }
});

test('i18n review: the English dictionary has no Portuguese words, double spaces or ASCII apostrophes', function () {
  var D = IMM.i18n.DICT.en, k;
  for (k in D) {
    if (!Object.prototype.hasOwnProperty.call(D, k)) { continue; }
    ok(!PT_WORDS.test(D[k]), k + ' looks Portuguese: ' + D[k]);
    ok(!/  /.test(D[k].replace(/^\s+/, '')), k + ' has a double space');
    ok(D[k].indexOf("'") < 0, k + ' uses an ASCII apostrophe: ' + D[k]);
  }
});

test('i18n review: texts stay within 0.4x-1.6x of the other language (tight layouts)', function () {
  var en = IMM.i18n.DICT.en, pt = IMM.i18n.DICT['pt-BR'], k, ratio;
  for (k in en) {
    if (!Object.prototype.hasOwnProperty.call(en, k)) { continue; }
    ratio = en[k].length / pt[k].length;
    ok(ratio < 1.6 && ratio > 0.4, k + ' length ratio ' + ratio.toFixed(2));
  }
});

test('i18n review: setLocale(any pt tag) switches the real screens, and back', function () {
  IMM.i18n.setLocale('pt_BR');
  eq(IMM.ui.screenFor({ state: 'PAIR', reason: null, mode: 'pair', attempt: 0, rememberLimit: false }, { attempt: 0 }).title, 'Parear este iPad');
  IMM.i18n.setLocale('en-US');
  eq(IMM.ui.screenFor({ state: 'PAIR', reason: null, mode: 'pair', attempt: 0, rememberLimit: false }, { attempt: 0 }).title, 'Pair this iPad');
  IMM.i18n.setLocale('');
  eq(IMM.i18n.locale(), 'en');
});
