// Inertia and long-press right click of js/touch.js, against a fake video, fake timers and a fake clock. ES5.
function touchRig() {
  var r = { now: 0, timers: [], listeners: {}, sent: [], prevented: 0, on: true, panel: false, diag: false, zoomed: 1, toggles: 0 };
  Date.now = function () { return r.now; };
  window.setTimeout = function (f, ms) { r.timers.push({ f: f, at: r.now + ms, on: true }); return r.timers.length; };
  window.clearTimeout = function (id) { if (r.timers[id - 1]) { r.timers[id - 1].on = false; } };
  window.document = { hidden: false };
  window.IMM.touch.attach({
    video: {
      videoWidth: 1024, videoHeight: 768,
      getBoundingClientRect: function () { return { left: 0, top: 0, width: 1024, height: 768 }; },
      addEventListener: function (n, f) { r.listeners[n] = f; }
    },
    enabled: function () { return r.on; },
    overlayVisible: function () { return r.panel; },
    diagVisible: function () { return r.diag; },
    toggleOverlay: function () { r.toggles++; r.panel = !r.panel; },
    zoom: function () { return r.zoomed; },
    send: function (m) { m.at = r.now; r.sent.push(m); }
  });
  r.advance = function (ms) {
    var end = r.now + ms, i, next;
    for (;;) {
      next = null;
      for (i = 0; i < r.timers.length; i++) {
        if (r.timers[i].on && r.timers[i].at <= end && (next === null || r.timers[i].at < next.at)) { next = r.timers[i]; }
      }
      if (!next) { break; }
      r.now = next.at; next.on = false; next.f();
    }
    r.now = end;
  };
  r.touch = function (name, pts) {
    r.listeners['touch' + name]({ touches: pts.map(function (p) { return { clientX: p[0], clientY: p[1] }; }), preventDefault: function () { r.prevented++; } });
  };
  // Six 16 ms moves of `step` px downwards, then `rest` ms still, then release.
  r.flick = function (step, rest) {
    var i;
    r.touch('start', [[512, 200]]);
    for (i = 1; i <= 6; i++) { r.advance(16); r.touch('move', [[512, 200 + i * step]]); }
    r.advance(rest || 0);
    r.touch('end', []);
  };
  r.tap = function () { r.touch('start', [[512, 384]]); r.advance(20); r.touch('end', []); };
  r.kinds = function (kind) { return r.sent.filter(function (m) { return m.kind === kind; }); };
  return r;
}

test('inertia: keeps scrolling after release, decays, and ends', function () {
  var r = touchRig();
  r.flick(20);
  var released = r.sent.length, sum = 0, i;
  r.advance(5000);
  var tail = r.sent.slice(released);
  ok(tail.length > 10, 'messages ' + tail.length);
  for (i = 0; i < tail.length; i++) {
    eq([tail[i].kind, tail[i].x, tail[i].y, tail[i].dx], ['scroll', 0.5, 200 / 768, 0]);
    ok(tail[i].dy > 0, 'direction ' + tail[i].dy);
    if (i > 0) { ok(tail[i].dy < tail[i - 1].dy, 'decays at ' + i); ok(tail[i].at - tail[i - 1].at === 33, 'batch ' + i); }
    sum += tail[i].dy;
  }
  ok(sum > 100 && sum < 3 * 325 + 1, 'sum ' + sum);
  ok(tail[tail.length - 1].at - tail[0].at <= 2000, 'duration');
  var count = r.sent.length;
  r.advance(5000); eq(r.sent.length, count);
});

test('inertia: speed and duration are capped', function () {
  var r = touchRig();
  r.flick(400);
  var released = r.sent.length, sum = 0;
  r.advance(10000);
  r.sent.slice(released).forEach(function (m) { sum += m.dy; });
  ok(sum <= 3 * 325 + 0.001, 'sum ' + sum);
  ok(r.sent[r.sent.length - 1].at <= 96 + 2000, 'ends ' + r.sent[r.sent.length - 1].at);
});

test('inertia: none when the finger rests before release, or moves slowly', function () {
  var r = touchRig();
  r.flick(20, 150);
  var count = r.sent.length;
  r.advance(3000); eq(r.sent.length, count);
  r.flick(1);
  count = r.sent.length;
  r.advance(3000); eq(r.sent.length, count);
});

test('inertia: none after touchcancel', function () {
  var r = touchRig();
  r.touch('start', [[512, 200]]); r.advance(16); r.touch('move', [[512, 260]]); r.touch('cancel', []);
  var count = r.sent.length;
  r.advance(3000); eq(r.sent.length, count);
});

[['touch control off or socket down', function (r) { r.on = false; }],
  ['page hidden', function () { window.document.hidden = true; }],
  ['panel open', function (r) { r.panel = true; }],
  ['Diagnostics open', function (r) { r.diag = true; }],
  ['a second finger', function (r) { r.touch('start', [[400, 300], [600, 300]]); }]
].forEach(function (c) {
  test('inertia: stops at once on ' + c[0], function () {
    var r = touchRig();
    r.flick(20); r.advance(100);
    var count = r.sent.length;
    c[1](r);
    r.advance(100); eq(r.sent.length, count);
    r.on = true; r.panel = false; r.diag = false; window.document.hidden = false;
    r.advance(3000); eq(r.sent.length, count, 'does not resume');
  });
});

test('inertia: the touch that only stops it does not click; the next one does', function () {
  var r = touchRig();
  r.flick(20); r.advance(100);
  var count = r.sent.length, prevented = r.prevented;
  r.tap();
  r.advance(3000);
  eq(r.sent.length, count); eq(r.prevented, prevented + 1);
  r.tap();
  eq(r.sent[r.sent.length - 1].kind, 'tap');
});

test('inertia: holding the touch that stopped it does not right click, a corner still opens the panel', function () {
  var r = touchRig();
  r.flick(20); r.advance(100);
  r.touch('start', [[512, 384]]); r.advance(700); r.touch('end', []);
  eq(r.kinds('right-click').length, 0); eq(r.kinds('tap').length, 0);
  r.flick(20); r.advance(100);
  r.touch('start', [[1000, 20]]); r.advance(700);
  eq(r.toggles, 1);
});

test('hold: right click once, at the point, with the finger still down; release adds nothing', function () {
  var r = touchRig();
  r.touch('start', [[256, 192]]);
  r.advance(599); eq(r.sent.length, 0);
  r.advance(1);
  eq(r.sent.length, 1);
  eq([r.sent[0].kind, r.sent[0].x, r.sent[0].y, r.sent[0].dx, r.sent[0].dy], ['right-click', 0.25, 0.25, 0, 0]);
  r.advance(2000); r.touch('move', [[256, 400]]); r.touch('end', []); r.advance(2000);
  eq(r.sent.length, 1); eq(r.prevented, 1); eq(r.toggles, 0);
});

test('hold: works zoomed in; a zoomed drag still belongs to Safari', function () {
  var r = touchRig();
  r.zoomed = 2;
  r.touch('start', [[512, 384]]); r.advance(650); r.touch('end', []);
  eq(r.kinds('right-click').length, 1);
  var prevented = r.prevented;
  r.touch('start', [[512, 384]]); r.touch('move', [[560, 384]]); r.advance(650); r.touch('end', []); r.advance(3000);
  eq(r.sent.length, 1); eq(r.prevented, prevented);
});

test('hold: a corner opens the panel and never right clicks', function () {
  var r = touchRig();
  r.touch('start', [[20, 750]]); r.advance(650); r.touch('end', []);
  eq(r.toggles, 1); eq(r.sent.length, 0);
});

test('hold: no right click with the panel or Diagnostics open, even if the panel closes during the hold', function () {
  var r = touchRig();
  r.panel = true;
  r.touch('start', [[512, 384]]); r.advance(650); r.touch('end', []);
  r.panel = true;
  r.touch('start', [[512, 384]]); r.advance(300); r.panel = false; r.advance(350); r.touch('end', []);
  r.diag = true;
  r.touch('start', [[512, 384]]); r.advance(650); r.touch('end', []);
  eq(r.sent.length, 0);
});

test('hold: cancelled by a second finger or by the control going off', function () {
  var r = touchRig();
  r.touch('start', [[512, 384]]); r.touch('start', [[512, 384], [600, 384]]); r.advance(650); r.touch('end', []);
  r.touch('start', [[512, 384]]); r.on = false; r.advance(650); r.touch('end', []);
  eq(r.sent.length, 0);
});

test('BH1 zoomed: holding the visible screen corner opens the panel', function () {
  var r = touchRig();
  r.zoomed = 2; window.innerWidth = 512; window.innerHeight = 384; window.pageXOffset = 256; window.pageYOffset = 192;
  r.touch('start', [[266, 202]]); r.advance(650); r.touch('end', []);
  eq([r.toggles, r.kinds('right-click').length], [1, 0]);
});
test('BH2 staggered pinch sends nothing', function () {
  var r = touchRig();
  r.touch('start', [[400, 300]]); r.advance(16); r.touch('move', [[388, 300]]);
  r.touch('start', [[388, 300], [600, 300]]); r.advance(700); r.touch('end', [[600, 300]]); r.touch('end', []); r.advance(3000);
  eq(r.sent, []);
});
test('BH3 panel open: drag does not scroll the Mac', function () {
  var r = touchRig(); r.panel = true;
  r.touch('start', [[512, 300]]); r.advance(16); r.touch('move', [[512, 360]]); r.advance(50); r.touch('end', []);
  eq(r.kinds('scroll').length, 0);
});
test('BH4 pinch leftover, cancel and hold-drag', function () {
  var r = touchRig();
  r.touch('start', [[400, 300]]); r.touch('start', [[400, 300], [600, 300]]); r.touch('end', [[600, 300]]);
  r.touch('move', [[700, 500]]); r.advance(700); r.touch('end', []); r.advance(3000);
  eq(r.sent, []);
  r.touch('start', [[400, 300]]); r.touch('cancel', []); r.advance(700); eq(r.sent, []);
  r.touch('start', [[400, 300]]); r.advance(700); r.touch('move', [[400, 500]]); r.touch('end', []); r.advance(3000);
  eq(r.sent.map(function (m) { return m.kind; }), ['right-click']);
});
