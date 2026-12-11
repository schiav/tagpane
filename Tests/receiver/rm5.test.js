// R-M5 guards (bug-hunter). `test` pins what holds today; `xtest` holds reproductions of open findings
// (change xtest -> test once the finding is fixed). Currently none open.
load('Resources/receiver/js/connection.js');
load('Resources/receiver/js/i18n.js');
load('Resources/receiver/js/ui.js');
IMM.i18n.setLocale('pt-BR'); // the assertions below read the pt-BR texts
var C = IMM.connection;
function xtest(name, fn) { /* open finding: not registered so verify.sh stays green */ }
function run(m, evs) { var fx = [], i, r; for (i = 0; i < evs.length; i++) { r = C.reduce(m, evs[i]); m = r.model; fx = fx.concat(r.effects); } return { m: m, fx: fx }; }
function kinds(fx) { var o = [], i; for (i = 0; i < fx.length; i++) { o.push(fx[i].type); } return o; }

// Safari 12 (plan §2.3): the CSS must not use what it lacks. Comment text is stripped first.
test('rm5: css has no Safari 13+ features (gap, clamp, inset prop, aspect-ratio, :is/:where, dialog)', function () {
  var files = ['Resources/receiver/css/style.css', 'Resources/receiver/css/tokens.css'], i, css, bad = [];
  for (i = 0; i < files.length; i++) {
    css = read(files[i]).replace(/\/\*[\s\S]*?\*\//g, '');
    if (/(^|[;{\s])(row-|column-)?gap\s*:/.test(css)) { bad.push(files[i] + ': gap'); }
    if (/clamp\(|min\(|max\(/.test(css.replace(/(min|max)-/g, ''))) { bad.push(files[i] + ': clamp/min()/max()'); }
    if (/(^|[;{\s])inset\s*:/.test(css)) { bad.push(files[i] + ': inset'); }
    if (/aspect-ratio|:is\(|:where\(|dialog|:focus-visible|backdrop-filter\s*:\s*[^-]/.test(css)) { bad.push(files[i] + ': aspect/:is/:where/dialog/focus-visible'); }
  }
  eq(bad, []);
});

test('rm5: index.html has no <dialog> and no inline script', function () {
  var h = read('Resources/receiver/index.html');
  ok(!/<dialog/i.test(h)); ok(!/<script(?![^>]*\ssrc=)/i.test(h));
});

test('rm5: no classList.toggle with two arguments, no innerHTML, no Object.assign in receiver js', function () {
  var files = ['protocol', 'storage', 'connection', 'media', 'ui', 'main'], i, src, bad = [];
  for (i = 0; i < files.length; i++) {
    src = read('Resources/receiver/js/' + files[i] + '.js').replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '');
    if (/classList\s*\.\s*toggle\s*\([^)]*,/.test(src)) { bad.push(files[i] + ': toggle2'); }
    if (/innerHTML|Object\.assign|\.includes\(|\.startsWith\(|\.padStart\(|Array\.from|\.finally\(/.test(src)) { bad.push(files[i] + ': es6 api'); }
  }
  eq(bad, []);
});

test('rm5: every protocol error code reaches a screen (known one, or the generic fallback) with a title and a lead', function () {
  var src = read('Sources/MonitorCore/Protocol.swift'), re = /case \w+ = "([A-Z_]+)"/g, m, n = 0, s;
  while ((m = re.exec(src)) !== null) {
    s = IMM.ui.screenFor({ state: 'RETRY', reason: m[1], attempt: 1 }, { attempt: 1, nextInSeconds: 5 });
    ok(s.title && s.lead, m[1] + ' has no screen'); n++;
  }
  ok(n >= 25, 'parsed ' + n + ' codes');
});

// ---- findings fixed in F-RM5 ----
test('rm5 I1: BUSY while pairing (no credential) goes back to PAIR and never reconnects with an empty PIN', function () {
  var r = run(C.initial(), [{ type: 'start', hasCredential: false }, { type: 'pair-submit' }, { type: 'server-error', code: 'BUSY' }]);
  eq(r.m.state, 'PAIR'); eq(r.m.reason, 'BUSY'); eq(r.m.hasCredential, false);
  var t = run(r.m, [{ type: 'retry-timer' }]), n = run(r.m, [{ type: 'retry-now' }]);
  eq(kinds(t.fx).indexOf('connect'), -1, 'retry-timer reconnects in pair mode');
  eq(kinds(n.fx).indexOf('connect'), -1, 'retry-now reconnects in pair mode');
});
