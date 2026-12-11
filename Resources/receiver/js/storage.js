// Credential persistence for the receiver (plan §3.3, D-P2 revised by R-M4/M2). ES5.
// Only localStorage holds the credential. The old backup cookie is gone (it sent the full token to any
// HTTPS service on the same host, on any port); on load we just expire any copy older versions wrote.
// If localStorage loses the credential the iPad goes back to "Parear". I/O is injected so it is testable.
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  var LOCAL_KEY = 'imm.credential';
  var COOKIE_NAME = 'imm_cred'; // legacy: only ever expired, never written with a value
  var ID_RE = /^[0-9a-f]{32}$/;
  var TOKEN_RE = /^[A-Za-z0-9_-]{43}$/;

  function valid(c) {
    return !!c && typeof c === 'object' && typeof c.deviceId === 'string' && typeof c.token === 'string' &&
      ID_RE.test(c.deviceId) && TOKEN_RE.test(c.token);
  }

  function pick(c) { return { deviceId: c.deviceId, token: c.token }; }
  function same(a, b) { return !!a && !!b && a.deviceId === b.deviceId && a.token === b.token; }

  // `document.cookie = ...` string that EXPIRES the legacy cookie, with the same Path/Secure/SameSite it
  // was written with so the browser matches and removes it. Never carries a value.
  function legacyCookieExpiry() {
    return COOKIE_NAME + '=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/; Secure; SameSite=Strict';
  }

  // Backends: local {getItem,setItem,removeItem}; optional purgeLegacyCookie() expires the old cookie.
  function create(backends) {
    var local = backends && backends.local, purge = backends && backends.purgeLegacyCookie;

    function readLocal() {
      try {
        var raw = local.getItem(LOCAL_KEY);
        if (typeof raw !== 'string') { return null; }
        var c = JSON.parse(raw);
        return valid(c) ? pick(c) : null;
      } catch (e) { return null; }
    }
    function writeLocal(c) {
      try { local.setItem(LOCAL_KEY, JSON.stringify(pick(c))); } catch (e) { /* verified by read-back */ }
    }
    function purgeLegacy() {
      try { if (purge) { purge(); } } catch (e) { /* best effort */ }
    }

    // Writes and confirms by reading back: only then may the UI say "Pareado" (a forced close right
    // after a write can lose the data).
    function save(c) {
      if (!valid(c)) { return false; }
      writeLocal(c);
      return same(readLocal(), c);
    }

    // Never throws. Also expires the legacy cookie left by earlier versions.
    function load() {
      purgeLegacy();
      return readLocal();
    }

    // Removes the credential (DEVICE_REVOKED / DEVICE_UNKNOWN). True when it does not survive.
    function clear() {
      try { local.removeItem(LOCAL_KEY); } catch (e) { /* checked below */ }
      purgeLegacy();
      return readLocal() === null;
    }

    return { save: save, load: load, clear: clear };
  }

  // Real backends for the browser; each access is guarded because localStorage may throw.
  function browser(win, doc) {
    var local = {
      getItem: function (k) { return win.localStorage.getItem(k); },
      setItem: function (k, v) { win.localStorage.setItem(k, v); },
      removeItem: function (k) { win.localStorage.removeItem(k); }
    };
    return create({ local: local, purgeLegacyCookie: function () { doc.cookie = legacyCookieExpiry(); } });
  }

  IMM.storage = {
    create: create,
    browser: browser,
    legacyCookieExpiry: legacyCookieExpiry,
    LOCAL_KEY: LOCAL_KEY,
    COOKIE_NAME: COOKIE_NAME
  };
})(typeof window !== 'undefined' ? window : this);
