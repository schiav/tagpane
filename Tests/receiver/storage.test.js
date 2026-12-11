// Tests for Resources/receiver/js/storage.js (credential in localStorage only, with test doubles). ES5 only.
var S = IMM.storage;
var ID = '0123456789abcdef0123456789abcdef';
var TOKEN = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopq'; // 43 base64url chars
var CRED = { deviceId: ID, token: TOKEN };

function fakeLocal(opts) {
  opts = opts || {};
  var data = {};
  return {
    data: data,
    getItem: function (k) {
      if (opts.throwOnGet) { throw new Error('denied'); }
      return Object.prototype.hasOwnProperty.call(data, k) ? data[k] : null;
    },
    setItem: function (k, v) {
      if (opts.throwOnSet) { throw new Error('quota'); }
      if (!opts.dropWrites) { data[k] = String(v); }
    },
    removeItem: function (k) { if (!opts.keepOnRemove) { delete data[k]; } }
  };
}
function fakePurge() {
  var st = { purged: 0 };
  st.purge = function () { st.purged++; };
  return st;
}
function make(l, p) { return S.create({ local: l, purgeLegacyCookie: p && p.purge }); }

test('load with nothing stored -> null', function () {
  eq(make(fakeLocal(), fakePurge()).load(), null);
});

test('save writes localStorage and confirms by reading back', function () {
  var l = fakeLocal(), s = make(l, fakePurge());
  eq(s.save(CRED), true);
  eq(make(l, fakePurge()).load(), CRED);
});

test('save reports false when the write is dropped or throws', function () {
  eq(make(fakeLocal({ dropWrites: true }), fakePurge()).save(CRED), false);
  eq(make(fakeLocal({ throwOnSet: true, throwOnGet: true }), fakePurge()).save(CRED), false);
});

test('save rejects malformed credentials without touching storage', function () {
  var l = fakeLocal(), s = make(l, fakePurge()), bad = [
    null, {}, { deviceId: ID }, { deviceId: 'zz', token: TOKEN }, { deviceId: ID, token: 'short' },
    { deviceId: ID, token: TOKEN + '=' }, { deviceId: ID.toUpperCase(), token: TOKEN },
    { deviceId: ID, token: 'a;b' + TOKEN.slice(3) }
  ], i;
  for (i = 0; i < bad.length; i++) { eq(s.save(bad[i]), false, 'case ' + i); }
  eq(l.data, {});
});

test('legacy cookie expiry string: no value, Max-Age=0, same Path/Secure/SameSite', function () {
  var x = S.legacyCookieExpiry();
  ok(x.indexOf('imm_cred=;') === 0, 'empty value');
  ok(x.indexOf('Max-Age=0') > 0, 'expired');
  ok(x.indexOf('; Path=/') > 0 && x.indexOf('; Secure') > 0 && x.indexOf('; SameSite=Strict') > 0, 'attrs');
});

test('load purges the legacy cookie and never restores from it', function () {
  var l = fakeLocal(), p = fakePurge();
  eq(make(l, p).load(), null);
  eq(p.purged, 1);
  eq(l.data, {});
});

test('browser(): only the cookie expiry is ever written to document.cookie, never the token', function () {
  var writes = [], l = fakeLocal(), doc = {}, i;
  Object.defineProperty(doc, 'cookie', {
    get: function () { return 'imm_cred=' + ID + '.' + TOKEN; },
    set: function (v) { writes.push(v); }
  });
  var s = S.browser({ localStorage: l }, doc);
  eq(s.load(), null, 'cookie is not a credential');
  eq(s.save(CRED), true);
  eq(s.load(), CRED);
  ok(writes.length >= 2, 'legacy cookie expired on each load');
  for (i = 0; i < writes.length; i++) {
    eq(writes[i], S.legacyCookieExpiry());
    ok(writes[i].indexOf(TOKEN) < 0, 'no token');
  }
});

test('corrupt localStorage -> null', function () {
  var l = fakeLocal();
  l.data['imm.credential'] = '{not json';
  eq(make(l, fakePurge()).load(), null);
  l.data['imm.credential'] = '{"deviceId":"x","token":"y"}';
  eq(make(l, fakePurge()).load(), null);
});

test('clear removes the credential, purges the legacy cookie, and a later load finds nothing', function () {
  var l = fakeLocal(), p = fakePurge(), s = make(l, p);
  s.save(CRED);
  eq(s.clear(), true);
  eq(s.load(), null);
  eq(l.data, {});
  ok(p.purged >= 1);
});

test('clear reports false when the credential survives', function () {
  var s = make(fakeLocal({ keepOnRemove: true }), fakePurge());
  s.save(CRED);
  eq(s.clear(), false);
});
