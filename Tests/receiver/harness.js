// Minimal assertion harness for the receiver's pure logic (ES5, runs in `jsc`).
var __tests = [];
function test(name, fn) { __tests.push({ name: name, fn: fn }); }
function eq(actual, expected, msg) {
  var a = JSON.stringify(actual), e = JSON.stringify(expected);
  if (a !== e) { throw new Error((msg || 'eq') + ': expected ' + e + ' got ' + a); }
}
function ok(cond, msg) { if (!cond) { throw new Error(msg || 'ok failed'); } }
function runAll() {
  var failed = 0, i;
  for (i = 0; i < __tests.length; i++) {
    try { __tests[i].fn(); print('ok   ' + __tests[i].name); }
    catch (e) { failed++; print('FAIL ' + __tests[i].name + ' -- ' + e.message); }
  }
  print('receiver tests: ' + (__tests.length - failed) + '/' + __tests.length + ' passed');
  if (failed > 0) { throw new Error('failed'); }
}
