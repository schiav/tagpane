// js/i18n.js (I18N-2): dictionaries, locale resolution, interpolation, and the link between the markup/sources and
// the dictionary. Reads the real files (jsc `read`, cwd = repo root). ES5 only.
var D = IMM.i18n.DICT;

function keysOf(o) { var k, out = []; for (k in o) { if (Object.prototype.hasOwnProperty.call(o, k)) { out.push(k); } } return out.sort(); }
function placeholders(s) { var m, out = [], re = /\{([A-Za-z0-9_]+)\}/g; while ((m = re.exec(s)) !== null) { out.push(m[1]); } return out.sort(); }
function has(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }

test('i18n: en and pt-BR have exactly the same keys', function () {
  eq(keysOf(D['pt-BR']), keysOf(D.en));
  ok(keysOf(D.en).length > 100, 'dictionary suspiciously small');
});

test('i18n: no empty value, and both languages use the same placeholders', function () {
  var ks = keysOf(D.en), i;
  for (i = 0; i < ks.length; i++) {
    ok(typeof D.en[ks[i]] === 'string' && D.en[ks[i]].length > 0, 'empty en: ' + ks[i]);
    ok(typeof D['pt-BR'][ks[i]] === 'string' && D['pt-BR'][ks[i]].length > 0, 'empty pt-BR: ' + ks[i]);
    eq(placeholders(D['pt-BR'][ks[i]]), placeholders(D.en[ks[i]]), 'placeholders of ' + ks[i]);
  }
});

test('i18n: resolve maps any pt* to pt-BR and the rest to en', function () {
  var r = IMM.i18n.resolve;
  eq(r('pt-br'), 'pt-BR'); eq(r('pt-BR'), 'pt-BR'); eq(r('pt-PT'), 'pt-BR'); eq(r('pt'), 'pt-BR'); eq(r('pt_BR'), 'pt-BR');
  eq(r('en-us'), 'en'); eq(r('en'), 'en'); eq(r('fr'), 'en'); eq(r('ptx'), 'en'); eq(r(undefined), 'en'); eq(r(null), 'en'); eq(r(''), 'en');
});

test('i18n: resolveNavigator walks navigator.languages in order, then falls back to navigator.language', function () {
  var r = IMM.i18n.resolveNavigator;
  eq(r({ languages: ['fr', 'pt-BR'], language: 'fr' }), 'pt-BR');
  eq(r({ languages: ['fr', 'de'], language: 'fr' }), 'en');
  eq(r({ languages: ['en-US', 'pt-BR'] }), 'en');
  eq(r({ languages: [], language: 'pt-BR' }), 'pt-BR');
  eq(r({ language: 'pt-PT' }), 'pt-BR');
  eq(r({}), 'en'); eq(r(undefined), 'en');
});

test('i18n: t uses the current language, falls back to en and then to the key', function () {
  IMM.i18n.setLocale('pt-BR'); eq(IMM.i18n.locale(), 'pt-BR'); eq(IMM.i18n.t('btn.back'), 'Voltar');
  IMM.i18n.setLocale('fr'); eq(IMM.i18n.locale(), 'en'); eq(IMM.i18n.t('btn.back'), 'Back');
  eq(IMM.i18n.t('no.such.key'), 'no.such.key');
  eq(IMM.i18n.t('toString'), 'toString', 'inherited Object properties are not keys');
});

test('i18n: interpolation replaces {name}, keeps unknown placeholders visible, and accepts numbers', function () {
  IMM.i18n.setLocale('en');
  eq(IMM.i18n.t('attempt.next', { n: 3, s: 30 }), '3 · next in 30 s');
  eq(IMM.i18n.t('attempt.next', { n: 0, s: 0 }), '0 · next in 0 s');
  eq(IMM.i18n.t('attempt.next', { n: 3 }), '3 · next in {s} s');
  eq(IMM.i18n.t('attempt.next'), '{n} · next in {s} s');
  IMM.i18n.setLocale('pt-BR');
  eq(IMM.i18n.t('attempt.next', { n: 7, s: 30 }), '7 · próxima em 30 s');
  eq(IMM.i18n.t('cap.error', { code: 'X$&Y' }), 'Erro · X$&Y', 'params are literal, not regexp replacement patterns');
});

test('i18n: the pt-BR texts moved from ui.js are unchanged', function () {
  var p = D['pt-BR'];
  eq(p['lead.play'], 'O iPad precisa de um toque para começar a exibir o vídeo.');
  eq(p['title.connecting'], 'Conectando ao Mac…');
  eq(p['err.permission.lead'], 'No Mac, abra Ajustes do Sistema › Privacidade e Segurança › Gravação de Tela e ative o Tagpane.');
});

// A tiny fake document for applyStatic.
function node(attrs) {
  return { textContent: '', attrs: attrs, getAttribute: function (n) { return has(this.attrs, n) ? this.attrs[n] : null; },
    setAttribute: function (n, v) { this.attrs[n] = v; } };
}

test('i18n: applyStatic fills data-i18n text, data-i18n-attr attributes and <html lang>', function () {
  var a = node({ 'data-i18n': 'btn.back' });
  var b = node({ 'data-i18n-attr': 'aria-label:video.label;content:meta.appTitle' });
  var doc = { documentElement: { lang: 'en' }, querySelectorAll: function () { return [a, b]; } };
  IMM.i18n.setLocale('pt-BR');
  eq(IMM.i18n.applyStatic(doc), 3);
  eq(a.textContent, 'Voltar'); eq(b.attrs['aria-label'], 'Tela do Mac'); eq(b.attrs.content, 'Tagpane'); eq(doc.documentElement.lang, 'pt-BR');
  IMM.i18n.setLocale('en');
  IMM.i18n.applyStatic(doc);
  eq(a.textContent, 'Back'); eq(b.attrs['aria-label'], 'Mac screen'); eq(doc.documentElement.lang, 'en');
});

test('i18n: applyStatic tolerates a document without querySelectorAll', function () {
  eq(IMM.i18n.applyStatic({}), 0); eq(IMM.i18n.applyStatic(null), 0);
});

var HTML = read('Resources/receiver/index.html');

test('i18n: every data-i18n key in index.html exists, and its initial content is the English text', function () {
  var re = /<([a-z0-9]+)\b([^>]*)\bdata-i18n="([^"]+)"[^>]*>([^<]*)</g, m, n = 0;
  while ((m = re.exec(HTML)) !== null) {
    ok(has(D.en, m[3]), 'unknown data-i18n key: ' + m[3]);
    eq(m[4], D.en[m[3]], 'initial content of ' + m[3]);
    n++;
  }
  ok(n >= 20, 'expected many data-i18n elements, found ' + n);
});

test('i18n: every data-i18n-attr pair in index.html exists, and the English attribute value matches', function () {
  var re = /<[^>]*data-i18n-attr="([^"]+)"[^>]*>/g, m, pairs, i, kv, tag, am, n = 0;
  while ((m = re.exec(HTML)) !== null) {
    tag = m[0]; pairs = m[1].split(';');
    for (i = 0; i < pairs.length; i++) {
      kv = pairs[i].split(':');
      ok(has(D.en, kv[1]), 'unknown data-i18n-attr key: ' + kv[1]);
      am = new RegExp('[ ]' + kv[0] + '="([^"]*)"').exec(tag);
      ok(am !== null, 'attribute ' + kv[0] + ' missing in ' + tag);
      eq(am[1], D.en[kv[1]], 'initial ' + kv[0]);
      n++;
    }
  }
  ok(n >= 3, 'expected data-i18n-attr elements, found ' + n);
});

test('i18n: index.html loads i18n.js before ui.js, with <html lang="en"> as the no-JS default', function () {
  ok(/<html lang="en">/.test(HTML));
  ok(HTML.indexOf('/js/i18n.js') > 0 && HTML.indexOf('/js/i18n.js') < HTML.indexOf('/js/ui.js'), 'i18n.js must come before ui.js');
});

test('i18n: CSP stays strict: every script is external, no inline handlers or style attributes', function () {
  var scripts = HTML.match(/<script\b[^>]*>/g) || [], i;
  ok(scripts.length >= 7);
  for (i = 0; i < scripts.length; i++) { ok(/\bsrc="\/js\/[a-z0-9]+\.js"/.test(scripts[i]), 'inline script: ' + scripts[i]); }
  ok(!/<script\b[^>]*>[^<]+<\/script>/.test(HTML), 'script with a body');
  ok(!/\son[a-z]+=/i.test(HTML), 'inline event handler');
  ok(!/\sstyle=/i.test(HTML), 'inline style attribute');
});

test('i18n: every literal t(\'key\') in the receiver sources exists in the dictionary', function () {
  var files = ['ui', 'main', 'media', 'connection'], i, src, re, m, n = 0;
  for (i = 0; i < files.length; i++) {
    src = read('Resources/receiver/js/' + files[i] + '.js');
    re = /\bt\('([A-Za-z0-9_.]+)'/g;
    while ((m = re.exec(src)) !== null) { ok(has(D.en, m[1]), files[i] + '.js uses unknown key ' + m[1]); n++; }
  }
  ok(n >= 40, 'expected many t() calls, found ' + n);
});

test('i18n: no Portuguese is left hard-coded in ui.js, main.js, media.js or connection.js', function () {
  var files = ['ui', 'main', 'media', 'connection'], i, j, src, lines, bad = [];
  for (i = 0; i < files.length; i++) {
    lines = read('Resources/receiver/js/' + files[i] + '.js').split('\n');
    for (j = 0; j < lines.length; j++) {
      if (/^\s*(\/\/|\/?\*)/.test(lines[j])) { continue; }
      if (/'[^']*[ãõçáéíóúâêô][^']*'/.test(lines[j])) { bad.push(files[i] + ':' + (j + 1)); }
    }
  }
  eq(bad, []);
});
