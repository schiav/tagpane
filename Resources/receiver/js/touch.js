// Touch control. Turns one-finger gestures on the video into tap/scroll/right-click messages for the Mac. ES5.
// Tap = click; one-finger drag = scroll (only at 100% zoom), coasting after a flick; holding still = right click,
// or Tagpane's own overlay on a corner.
// Two fingers, and dragging while zoomed in, are left to Safari (pinch zoom and panning).
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  var SLOP = 10;        // CSS px (at 100% zoom) a finger may wander and still be a tap
  var HOLD_MS = 600;    // longer than this is not a tap
  var CORNER = 90;      // CSS px, size of the corner areas that open the overlay
  var FLUSH_MS = 33;    // about 30 scroll messages per second
  var ZOOMED = 1.02;

  // Inertia after a flick; tune on the iPad. Speeds in CSS px per ms, times in ms.
  var VELOCITY_WINDOW_MS = 100;  // only the end of the drag counts, so a finger at rest does not coast
  var COAST_MIN_SPEED = 0.1;     // slower releases do not coast
  var COAST_MAX_SPEED = 3;
  var COAST_STOP_SPEED = 0.02;
  var COAST_TAU_MS = 325;        // exponential decay; total distance <= speed * tau
  var COAST_MAX_MS = 2000;

  // Where the image is inside the video box (object-fit: contain leaves bars).
  function imageRect(box, vw, vh) {
    if (!(vw > 0 && vh > 0 && box.width > 0 && box.height > 0)) { return null; }
    var k = Math.min(box.width / vw, box.height / vh);
    var w = vw * k, h = vh * k;
    return { left: box.left + (box.width - w) / 2, top: box.top + (box.height - h) / 2, width: w, height: h, scale: k };
  }

  // Client point -> fraction of the image; null on the black bars.
  function fraction(img, x, y) {
    var fx = (x - img.left) / img.width, fy = (y - img.top) / img.height;
    return fx >= 0 && fx <= 1 && fy >= 0 && fy <= 1 ? { x: fx, y: fy } : null;
  }

  function inCorner(box, x, y) {
    var dx = Math.min(x - box.left, box.left + box.width - x);
    var dy = Math.min(y - box.top, box.top + box.height - y);
    return dx <= CORNER && dy <= CORNER;
  }

  // What a pinched page actually shows; its corners are the ones the finger can reach.
  function visibleBox() {
    return { left: root.pageXOffset, top: root.pageYOffset, width: root.innerWidth, height: root.innerHeight };
  }

  // Safari 12 has no visualViewport: innerWidth shrinks as the page is pinched.
  function pageZoom() {
    var d = root.document && root.document.documentElement;
    return d && d.clientWidth > 0 && root.innerWidth > 0 ? d.clientWidth / root.innerWidth : 1;
  }

  // Release velocity from the moves [{ t, dx, dy }] of the last VELOCITY_WINDOW_MS; null = too slow to coast.
  function releaseVelocity(moves, startedAt, now) {
    var sx = 0, sy = 0, i;
    for (i = 0; i < moves.length; i++) {
      if (now - moves[i].t < VELOCITY_WINDOW_MS) { sx += moves[i].dx; sy += moves[i].dy; }
    }
    // The floor keeps a single early move from reading as a huge speed.
    var span = Math.max(FLUSH_MS, Math.min(VELOCITY_WINDOW_MS, now - startedAt));
    var vx = sx / span, vy = sy / span;
    var speed = Math.sqrt(vx * vx + vy * vy);
    if (speed < COAST_MIN_SPEED) { return null; }
    var k = Math.min(1, COAST_MAX_SPEED / speed);
    return { x: vx * k, y: vy * k };
  }

  // o: { video, enabled(), send({kind,x,y,dx,dy}), overlayVisible(), diagVisible(), toggleOverlay(), zoom() (tests) }
  function attach(o) {
    var video = o.video;
    var zoom = o.zoom || pageZoom;
    // { mode: 'wait'|'scroll'|'held'|'ignore', x0, y0, x, y, at, img, zoom, dx, dy, t0, moves }
    var g = null;
    var coast = null; // { vx, vy, t0, last, at, scale, timer }
    var holdTimer = null;
    var flushTimer = null;

    function stopHold() { if (holdTimer !== null) { root.clearTimeout(holdTimer); holdTimer = null; } }

    function stopFlush() { if (flushTimer !== null) { root.clearTimeout(flushTimer); flushTimer = null; } }

    function flush() {
      stopFlush();
      if (!g || g.mode !== 'scroll' || (g.dx === 0 && g.dy === 0) || panelOpen()) { return; }
      o.send({ kind: 'scroll', x: g.at.x, y: g.at.y, dx: g.dx / g.img.scale, dy: g.dy / g.img.scale });
      g.dx = 0; g.dy = 0;
    }

    // A second finger means pinch: the scroll not sent yet was the start of it, so it is dropped.
    function ignore() { stopFlush(); stopHold(); g = { mode: 'ignore' }; }

    function panelOpen() { return o.overlayVisible() || o.diagVisible(); }

    // enabled() is false once the Mac turns control off or the session/socket is gone.
    function mayCoast() { return o.enabled() && !panelOpen() && !(root.document && root.document.hidden); }

    // Returns true when it interrupted a scroll that was still coasting.
    function stopCoast() {
      if (!coast) { return false; }
      var running = mayCoast();
      root.clearTimeout(coast.timer);
      coast = null;
      return running;
    }

    function coastStep() {
      var c = coast, now = Date.now();
      if (!mayCoast() || now - c.t0 > COAST_MAX_MS) { coast = null; return; }
      var k = Math.exp(-(now - c.last) / COAST_TAU_MS);
      var reach = COAST_TAU_MS * (1 - k) / c.scale;
      o.send({ kind: 'scroll', x: c.at.x, y: c.at.y, dx: c.vx * reach, dy: c.vy * reach });
      c.vx *= k; c.vy *= k; c.last = now;
      if (Math.sqrt(c.vx * c.vx + c.vy * c.vy) < COAST_STOP_SPEED) { coast = null; return; }
      c.timer = root.setTimeout(coastStep, FLUSH_MS);
    }

    function startCoast(from) {
      var now = Date.now();
      var v = releaseVelocity(from.moves, from.t0, now);
      if (!v || !mayCoast()) { return; }
      coast = { vx: v.x, vy: v.y, t0: now, last: now, at: from.at, scale: from.img.scale,
        timer: root.setTimeout(coastStep, FLUSH_MS) };
    }

    // The finger stayed still for HOLD_MS: overlay on a corner, right click elsewhere.
    function onHold(corner, interrupted) {
      holdTimer = null;
      if (!g || g.mode !== 'wait') { return; }
      g.mode = 'held';
      if (corner) {
        if (!o.overlayVisible()) { o.toggleOverlay(); }
        return;
      }
      // g.panel: the overlay may hide itself during the hold; that hold was still meant for it.
      if (interrupted || g.panel || panelOpen() || !g.at || !o.enabled()) { return; }
      o.send({ kind: 'right-click', x: g.at.x, y: g.at.y, dx: 0, dy: 0 });
    }

    function onStart(ev) {
      var interrupted = stopCoast(); // any new touch stops the coasting, and that touch does not click
      if (!o.enabled()) { g = null; return; }
      if (ev.touches.length !== 1) { ignore(); return; }
      var t = ev.touches[0];
      var box = video.getBoundingClientRect();
      var img = imageRect(box, video.videoWidth, video.videoHeight);
      stopHold();
      if (!img) { g = { mode: 'ignore' }; return; }
      g = { mode: 'wait', x0: t.clientX, y0: t.clientY, x: t.clientX, y: t.clientY,
        at: fraction(img, t.clientX, t.clientY), img: img, zoom: zoom(), dx: 0, dy: 0,
        t0: Date.now(), moves: [], panel: panelOpen(), interrupted: interrupted };
      var corner = inCorner(g.zoom > ZOOMED ? visibleBox() : box, t.clientX, t.clientY);
      holdTimer = root.setTimeout(function () { onHold(corner, interrupted); }, HOLD_MS);
    }

    function onMove(ev) {
      if (!g || g.mode === 'ignore' || g.mode === 'held') { return; }
      if (ev.touches.length !== 1) { ignore(); return; }
      var t = ev.touches[0];
      if (g.mode === 'wait') {
        var mx = (t.clientX - g.x0) * g.zoom, my = (t.clientY - g.y0) * g.zoom;
        if (mx * mx + my * my < SLOP * SLOP) { return; }
        stopHold();
        // Safari pans the zoomed page; a drag started over the panel or Diagnostics is meant for them.
        if (g.zoom > ZOOMED || !g.at || g.panel || panelOpen()) { g.mode = 'ignore'; return; }
        g.mode = 'scroll';
      }
      if (ev.cancelable !== false) { ev.preventDefault(); }
      var now = Date.now();
      g.moves.push({ t: now, dx: t.clientX - g.x, dy: t.clientY - g.y });
      while (now - g.moves[0].t >= VELOCITY_WINDOW_MS) { g.moves.shift(); }
      g.dx += t.clientX - g.x; g.dy += t.clientY - g.y;
      g.x = t.clientX; g.y = t.clientY;
      if (flushTimer === null) { flushTimer = root.setTimeout(function () { flushTimer = null; flush(); }, FLUSH_MS); }
    }

    function onEnd(ev) {
      if (!g) { return; }
      stopHold();
      flush();
      if (g.mode !== 'ignore' && ev.cancelable !== false) { ev.preventDefault(); } // no click, no double-tap zoom
      if (g.mode === 'wait') {
        if (o.overlayVisible()) { o.toggleOverlay(); }
        else if (!g.interrupted && g.at && o.enabled()) { o.send({ kind: 'tap', x: g.at.x, y: g.at.y, dx: 0, dy: 0 }); }
      }
      if (g.mode === 'scroll' && ev.touches.length === 0) { startCoast(g); }
      g = ev.touches.length > 0 ? { mode: 'ignore' } : null; // a finger left over from a pinch is not a gesture
    }

    function onCancel() { flush(); stopHold(); g = null; }

    var opt = { passive: false };
    video.addEventListener('touchstart', onStart, opt);
    video.addEventListener('touchmove', onMove, opt);
    video.addEventListener('touchend', onEnd, opt);
    video.addEventListener('touchcancel', onCancel, opt);
  }

  IMM.touch = { attach: attach, imageRect: imageRect, fraction: fraction, HOLD_MS: HOLD_MS, FLUSH_MS: FLUSH_MS };
})(typeof window !== 'undefined' ? window : this);
