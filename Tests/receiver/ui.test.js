// Pure view logic of ui.js (P41): which entry screen a model shows, and the device label from the UA. ES5 only.
// These tests pin the pt-BR texts (moved, not changed, by I18N-2); the English ones are at the end.
load('Resources/receiver/js/i18n.js');
IMM.i18n.setLocale('pt-BR');

function m(state, extra) {
  var o = { state: state, reason: null, mode: 'pair', attempt: 0, rememberLimit: false };
  var k;
  for (k in (extra || {})) { o[k] = extra[k]; }
  return o;
}

test('pair state shows the Parear screen with the code field', function () {
  var s = IMM.ui.screenFor(m('PAIR'), { attempt: 0, nextInSeconds: null });
  eq(s.name, 'pair'); eq(s.cap, 'Tagpane · pareamento'); eq(s.title, 'Parear este iPad');
  eq(s.showPin, true); eq(s.showAttempt, false); eq(s.error, false);
});

test('a refused pairing marks the message as an error', function () {
  eq(IMM.ui.screenFor(m('PAIR', { reason: 'AUTH_FAILED' }), { attempt: 0, nextInSeconds: null }).error, true);
  eq(IMM.ui.screenFor(m('PAIR', { reason: 'HOST_SLEEP' }), { attempt: 0, nextInSeconds: null }).error, false);
});

test('awaiting approval shows Aprove no Mac with Cancelar', function () {
  var s = IMM.ui.screenFor(m('AWAITING_APPROVAL'), { attempt: 0, nextInSeconds: null });
  eq(s.name, 'approve'); eq(s.title, 'Aprove no Mac'); eq(s.showPin, false); eq(s.disconnectLabel, 'Cancelar');
});

test('connecting shows the dots, and the attempt once there was one', function () {
  var s = IMM.ui.screenFor(m('CONNECTING'), { attempt: 0, nextInSeconds: null });
  eq(s.name, 'connect'); eq(s.title, 'Conectando ao Mac…'); eq(s.showDots, true); eq(s.showAttempt, false);
  s = IMM.ui.screenFor(m('CONNECTING', { attempt: 3 }), { attempt: 3, nextInSeconds: null });
  eq(s.showAttempt, true); eq(s.attemptText, '3');
});

test('retry shows the attempt and the countdown', function () {
  var s = IMM.ui.screenFor(m('RETRY', { reason: 'CONNECTION_LOST', attempt: 7 }), { attempt: 7, nextInSeconds: 30 });
  eq(s.name, 'retry'); eq(s.title, 'O Mac não respondeu'); eq(s.attemptText, '7 · próxima em 30 s'); eq(s.showAttempt, true);
  eq(s.showDots, false); eq(s.disconnectLabel, 'Desconectar');
});

test('retry for another reason keeps a generic title', function () {
  var s = IMM.ui.screenFor(m('RETRY', { reason: 'SOMETHING_NEW', attempt: 1 }), { attempt: 1, nextInSeconds: 2 });
  eq(s.title, 'Algo deu errado'); eq(s.cap, 'Erro · SOMETHING_NEW');
  eq(IMM.ui.screenFor(m('RETRY', { reason: 'UNKNOWN', attempt: 1 }), { attempt: 1, nextInSeconds: 2 }).cap, 'Status');
  eq(IMM.ui.screenFor(m('RETRY', { reason: 'bad code', attempt: 1 }), { attempt: 1, nextInSeconds: 2 }).cap, 'Status');
});

test('error screens by code: caption, title and lead from the prototype', function () {
  function r(code) { return IMM.ui.screenFor(m('RETRY', { reason: code, attempt: 1 }), { attempt: 1, nextInSeconds: 15 }); }
  var s = r('DISPLAY_FAILED');
  eq(s.cap, 'Erro · DISPLAY_FAILED'); eq(s.title, 'O Mac não conseguiu transmitir');
  ok(s.lead.indexOf('1024 × 768') >= 0 && s.lead.indexOf('outra resolução') >= 0 && s.lead.indexOf('menu do Tagpane') >= 0, s.lead);
  s = r('PERMISSION_REQUIRED');
  eq(s.cap, 'Erro · PERMISSION_REQUIRED'); eq(s.title, 'Falta uma permissão no Mac'); ok(s.lead.indexOf('Gravação de Tela') >= 0);
  eq(r('SOURCE_GONE').title, 'O Mac não conseguiu transmitir');
  eq(r('ICE_FAILED').title, 'A conexão de vídeo falhou');
  eq(r('HOST_SLEEP').cap, 'Status'); eq(r('HOST_SLEEP').title, 'O Mac foi para repouso');
  eq(r('NETWORK_CHANGED').title, 'A rede do Mac mudou');
  eq(r('HIDDEN').title, 'Em pausa');
  eq(r('CONNECTION_LOST').title, 'O Mac não respondeu');
  eq(r(null).title, 'O Mac não respondeu');
  eq(s.name, 'retry');
});

test('paused: user stop shows Desconectado with the last session, REPLACED says another session took over', function () {
  var d = { attempt: 0, nextInSeconds: null };
  var s = IMM.ui.screenFor(m('PAUSED', { reason: 'USER_STOP' }), d, { lastSession: '38 min · 29 fps' });
  eq(s.name, 'paused'); eq(s.title, 'Desconectado'); eq(s.showLast, true);
  ok(s.lead.indexOf('O Mac continua pronto') >= 0);
  eq(IMM.ui.screenFor(m('PAUSED', { reason: 'USER_STOP' }), d, {}).showLast, false);
  s = IMM.ui.screenFor(m('PAUSED', { reason: 'REPLACED' }), d, { lastSession: '1 min' });
  eq(s.showLast, false); ok(s.lead.indexOf('Outra sessão') >= 0);
});

test('view overrides: diagnostics, incompatible browser, tap to play, revoked device', function () {
  var d = { attempt: 0, nextInSeconds: null };
  eq(IMM.ui.screenFor(m('STREAMING'), d, { diag: true }).name, 'diag');
  eq(IMM.ui.screenFor(m('PAUSED'), d, { diag: true }).title, 'Detalhes da conexão');
  var s = IMM.ui.screenFor(m('BOOT'), d, { incompat: true });
  eq(s.name, 'incompat'); eq(s.title, 'Este navegador não consegue exibir');
  s = IMM.ui.screenFor(m('CONNECTING'), d, { needsPlay: true });
  eq(s.name, 'play'); eq(s.title, 'Toque para começar'); eq(s.cap, 'Pronto');
  eq(IMM.ui.screenFor(m('RETRY', { reason: 'CONNECTION_LOST', attempt: 1 }), d, { needsPlay: true }).name, 'retry');
  s = IMM.ui.screenFor(m('PAIR', { reason: 'DEVICE_REVOKED' }), d, {});
  eq(s.name, 'revoked'); eq(s.title, 'Este iPad foi esquecido'); eq(s.showPin, false); eq(s.connectLabel, 'Parear de novo');
  eq(IMM.ui.screenFor(m('PAIR', { reason: 'DEVICE_UNKNOWN' }), d, {}).name, 'revoked');
  s = IMM.ui.screenFor(m('PAIR', { reason: 'DEVICE_REVOKED' }), d, { revokedAck: true });
  eq(s.name, 'pair'); eq(s.showPin, true);
});

test('rate and duration texts', function () {
  eq(IMM.ui.rateText(null, null), '—');
  eq(IMM.ui.rateText(null, { fps: 29.4 }), '29 fps');
  eq(IMM.ui.rateText(null, { fps: null }), '— fps');
  eq(IMM.ui.rateText({ bytesReceived: 0, timestampMs: 0 }, { fps: 29, bytesReceived: 875000, timestampMs: 5000 }), '29 fps · 1,4 Mbps');
  eq(IMM.ui.rateText({ bytesReceived: 10, timestampMs: 0 }, { fps: 29, bytesReceived: 5, timestampMs: 5000 }), '29 fps');
  eq(IMM.ui.durationText(45000), '45 s'); eq(IMM.ui.durationText(12 * 60000 + 5000), '12 min');
  eq(IMM.ui.durationText(65 * 60000), '1 h 05 min'); eq(IMM.ui.durationText(-5), '0 s');
});

test('busy shows Monitor em uso', function () {
  var s = IMM.ui.screenFor(m('BUSY', { attempt: 1 }), { attempt: 1, nextInSeconds: 30 });
  eq(s.name, 'busy'); eq(s.title, 'Monitor em uso'); ok(s.lead.indexOf('Outro aparelho') >= 0); eq(s.attemptText, '1 · próxima em 30 s');
});

test('other states fall back to the idle screen', function () {
  eq(IMM.ui.screenFor(m('PAUSED'), { attempt: 0, nextInSeconds: null }).title, 'Desconectado');
  eq(IMM.ui.screenFor(m('FATAL'), { attempt: 0, nextInSeconds: null }).name, 'idle');
  eq(IMM.ui.screenFor(m('BOOT'), { attempt: 0, nextInSeconds: null }).name, 'idle');
});

test('device label from the user agent', function () {
  eq(IMM.ui.deviceLabel('Mozilla/5.0 (iPad; CPU OS 12_5_8 like Mac OS X) AppleWebKit/605.1.15'), 'iPad · iOS 12.5.8');
  eq(IMM.ui.deviceLabel('Mozilla/5.0 (iPhone; CPU iPhone OS 12_1 like Mac OS X)'), 'iPhone · iOS 12.1');
  eq(IMM.ui.deviceLabel('Something else'), 'Este aparelho');
  eq(IMM.ui.deviceLabel(undefined), 'Este aparelho');
});

test('F-RM5 I2: the Pareado screen and its two warning variants', function () {
  var d = { attempt: 0, nextInSeconds: null }, s = IMM.ui.screenFor(m('CONNECTING'), d, { paired: 'ok' });
  eq(s.name, 'paired'); eq(s.title, 'Pareado'); eq(s.showNext, true); eq(s.showContinue, false); eq(s.error, false);
  ok(s.lead.indexOf('Este iPad agora conecta sozinho') === 0, s.lead);
  s = IMM.ui.screenFor(m('CONNECTING'), d, { paired: 'limit' });
  eq(s.showContinue, true); ok(s.lead.indexOf('Este iPad não será lembrado: limite de aparelhos.') === 0, s.lead);
  s = IMM.ui.screenFor(m('CONNECTING'), d, { paired: 'savefail' });
  eq(s.showContinue, true); ok(s.lead.indexOf('não foi possível guardar o pareamento neste iPad') >= 0, s.lead);
  eq(IMM.ui.screenFor(m('STREAMING'), d, { paired: 'ok' }).name !== 'paired', true);
});

test('F-RM5 M5: FATAL shows the code in the caption', function () {
  var s = IMM.ui.screenFor(m('FATAL', { reason: 'UNSUPPORTED_CLIENT' }), { attempt: 0, nextInSeconds: null });
  eq(s.cap, 'Erro · UNSUPPORTED_CLIENT');
});

test('F-RM5 M4: approval screen tells where to click', function () {
  var s = IMM.ui.screenFor(m('AWAITING_APPROVAL'), { attempt: 0, nextInSeconds: null });
  ok(s.lead.indexOf('Clique em Aprovar no menu do Tagpane') === 0, s.lead);
});

test('F-RM5 M1: being forgotten is not a form error; BUSY and unknown codes are', function () {
  var d = { attempt: 0, nextInSeconds: null };
  eq(IMM.ui.screenFor(m('PAIR', { reason: 'DEVICE_REVOKED' }), d, { revokedAck: true }).error, false);
  eq(IMM.ui.screenFor(m('PAIR', { reason: 'BUSY' }), d).error, true);
  eq(IMM.ui.screenFor(m('PAIR', { reason: 'PERMISSION_REQUIRED' }), d).error, true);
});

// F-GP3: focus ring only under keyboard navigation.
function fakeKbdDoc() {
  var cls = {}, l = {};
  return {
    cls: cls, l: l,
    body: { classList: { add: function (c) { cls[c] = true; }, remove: function (c) { delete cls[c]; } } },
    addEventListener: function (t, fn) { l[t] = fn; }
  };
}
test('F-GP3: Tab and arrow keys turn kbd-nav on; touch and mouse turn it off', function () {
  var d = fakeKbdDoc(), keys = ['Tab', 'ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown'], i;
  ok(IMM.ui.trackKeyboard(d));
  for (i = 0; i < keys.length; i++) {
    d.l.touchstart(); ok(!d.cls['kbd-nav']);
    d.l.keydown({ key: keys[i] }); ok(d.cls['kbd-nav'], keys[i]);
  }
  d.l.mousedown(); ok(!d.cls['kbd-nav']);
  d.l.keydown({ keyCode: 9 }); ok(d.cls['kbd-nav']);
  d.l.touchstart(); ok(!d.cls['kbd-nav']);
});
test('F-GP3: other keys do not turn kbd-nav on; a missing body is tolerated', function () {
  var d = fakeKbdDoc();
  IMM.ui.trackKeyboard(d);
  d.l.keydown({ key: 'a', keyCode: 65 }); d.l.keydown({ key: 'Enter', keyCode: 13 });
  ok(!d.cls['kbd-nav']);
  eq(IMM.ui.trackKeyboard({}), false);
});

// English (the base language): same screens, same structure, English words.
function inEn(fn) { IMM.i18n.setLocale('en'); try { fn(); } finally { IMM.i18n.setLocale('pt-BR'); } }

test('en: pair, retry (countdown) and error screens read in English', function () {
  inEn(function () {
    var s = IMM.ui.screenFor(m('PAIR'), { attempt: 0, nextInSeconds: null });
    eq(s.cap, 'Tagpane · pairing'); eq(s.title, 'Pair this iPad');
    s = IMM.ui.screenFor(m('RETRY', { reason: 'CONNECTION_LOST', attempt: 7 }), { attempt: 7, nextInSeconds: 30 });
    eq(s.title, 'The Mac didn’t respond'); eq(s.attemptText, '7 · next in 30 s'); eq(s.cap, 'Status');
    eq(s.lead, 'It may be asleep or off this Wi-Fi network. The iPad will try again on its own.');
    s = IMM.ui.screenFor(m('RETRY', { reason: 'PERMISSION_REQUIRED', attempt: 1 }), { attempt: 1, nextInSeconds: 2 });
    eq(s.cap, 'Error · PERMISSION_REQUIRED'); eq(s.title, 'The Mac needs a permission');
    s = IMM.ui.screenFor(m('RETRY', { reason: 'SOMETHING_NEW', attempt: 1 }), { attempt: 1, nextInSeconds: 2 });
    eq(s.title, 'Something went wrong'); eq(s.cap, 'Error · SOMETHING_NEW');
  });
});

test('en: paused, play, approve and the Disconnect/Cancel labels', function () {
  inEn(function () {
    eq(IMM.ui.screenFor(m('PAUSED'), null, { lastSession: '3 min' }).title, 'Disconnected');
    eq(IMM.ui.screenFor(m('STREAMING'), null, { needsPlay: true }).title, 'Tap to start');
    var s = IMM.ui.screenFor(m('AWAITING_APPROVAL'), null);
    eq(s.title, 'Approve on the Mac'); eq(s.disconnectLabel, 'Cancel');
    eq(IMM.ui.screenFor(m('PAIR', { reason: 'DEVICE_REVOKED' }), null).connectLabel, 'Pair again');
  });
});

test('en: rate uses a decimal point, pt-BR a decimal comma; the device fallback is translated', function () {
  var a = { fps: 29.4, bytesReceived: 0, timestampMs: 0 }, b = { fps: 29.4, bytesReceived: 175000, timestampMs: 1000 };
  eq(IMM.ui.rateText(a, b), '29 fps · 1,4 Mbps');
  inEn(function () { eq(IMM.ui.rateText(a, b), '29 fps · 1.4 Mbps'); eq(IMM.ui.deviceLabel('x'), 'This device'); });
  eq(IMM.ui.deviceLabel('x'), 'Este aparelho');
});
