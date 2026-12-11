// P43: WCAG contrast of the colour tokens (css/tokens.css) for every text/background pair the receiver uses,
// and the structural accessibility metas in index.html. Reads the real files (jsc `read`, cwd = repo root). ES5.
function tokens() {
  var css = read('Resources/receiver/css/tokens.css'), re = /--([a-z0-9-]+):\s*(#[0-9A-Fa-f]{6})/g, m, out = {};
  while ((m = re.exec(css)) !== null) { out[m[1]] = m[2]; }
  return out;
}
function lin(c) { c = c / 255; return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); }
function lum(hex) {
  return 0.2126 * lin(parseInt(hex.substr(1, 2), 16)) + 0.7152 * lin(parseInt(hex.substr(3, 2), 16)) + 0.0722 * lin(parseInt(hex.substr(5, 2), 16));
}
function ratio(a, b) { var x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); }

test('P43: contrast helper matches known values', function () {
  ok(Math.abs(ratio('#000000', '#FFFFFF') - 21) < 0.001);
  ok(Math.abs(ratio('#777777', '#FFFFFF') - 4.48) < 0.01);
});

test('P43: every text pair reaches 4.5:1', function () {
  var t = tokens();
  var pairs = [['ink', 'paper'], ['caption', 'paper'], ['error', 'paper'], ['ok', 'paper'], ['on-accent', 'accent'], ['on-bg', 'bg'], ['on-bg-2', 'bg']];
  var i, r;
  for (i = 0; i < pairs.length; i++) {
    ok(t[pairs[i][0]] && t[pairs[i][1]], 'missing token for ' + pairs[i]);
    r = ratio(t[pairs[i][0]], t[pairs[i][1]]);
    ok(r >= 4.5, pairs[i][0] + ' on ' + pairs[i][1] + ' is ' + r.toFixed(2));
  }
});

test('P43: the accent is only for non-text marks and reaches 3:1 on the paper and on the page', function () {
  var t = tokens();
  ok(ratio(t.accent, t.paper) >= 3, 'accent on paper ' + ratio(t.accent, t.paper).toFixed(2));
  ok(ratio(t.accent, t.bg) >= 3, 'accent on bg ' + ratio(t.accent, t.bg).toFixed(2));
  ok(ratio(t.accent, t.paper) < 4.5, 'accent must not be promoted to text colour');
});

test('P43: index.html declares icons, launch images, language and live status', function () {
  var h = read('Resources/receiver/index.html');
  ok(/<html lang="pt-BR">/.test(h));
  ok(/rel="apple-touch-icon" sizes="152x152" href="\/icons\/apple-touch-icon-152\.png"/.test(h));
  ok(/rel="apple-touch-icon" sizes="167x167" href="\/icons\/apple-touch-icon-167\.png"/.test(h));
  ok(/rel="apple-touch-startup-image"[^>]*orientation: portrait[^>]*startup-portrait\.png/.test(h));
  ok(/rel="apple-touch-startup-image"[^>]*orientation: landscape[^>]*startup-landscape\.png/.test(h));
  ok(/id="status"[^>]*role="status"[^>]*aria-live="polite"/.test(h));
  ok(/<label id="pin-label"[^>]*for="pin-input"/.test(h));
});

test('P43: the stylesheet respects reduced motion and only uses motion inside keyframes it can turn off', function () {
  var c = read('Resources/receiver/css/style.css').replace(/\/\*[\s\S]*?\*\//g, '');
  ok(/@media \(prefers-reduced-motion: reduce\)/.test(c));
  ok(!/transition\s*:/.test(c), 'no transitions without a reduced-motion guard');
  ok(!/:focus-visible|:is\(|:where\(|clamp\(|aspect-ratio|\binset\s*:/.test(c), 'CSS beyond Safari 12');
});

test('P43: focusable controls have a visible focus style', function () {
  var c = read('Resources/receiver/css/style.css');
  ok(/body\.kbd-nav \.btn:focus/.test(c));
  ok(/body\.kbd-nav \.linkbtn:focus/.test(c));
  ok(!/(^|\n)\.(btn|linkbtn|overlay \.btn):focus/.test(c), 'no :focus rule outside body.kbd-nav');
});
