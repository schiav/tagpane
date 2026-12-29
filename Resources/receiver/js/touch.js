// SPIKE: touch control. Turns one-finger gestures on the video into tap/scroll messages for the Mac. ES5.
// Tap = click; one-finger drag = scroll (only at 100% zoom); holding a corner = Tagpane's own overlay.
// Two fingers, and dragging while zoomed in, are left to Safari (pinch zoom and panning).
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  var SLOP = 10;        // CSS px (at 100% zoom) a finger may wander and still be a tap
  var HOLD_MS = 600;    // longer than this is not a tap
  var CORNER = 90;      // CSS px, size of the corner areas that open the overlay
  var FLUSH_MS = 33;    // about 30 scroll messages per second
  var ZOOMED = 1.02;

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

  // Safari 12 has no visualViewport: innerWidth shrinks as the page is pinched.
  function pageZoom() {
    var d = root.document && root.document.documentElement;
    return d && d.clientWidth > 0 && root.innerWidth > 0 ? d.clientWidth / root.innerWidth : 1;
  }

  // o: { video, enabled(), send({kind,x,y,dx,dy}), overlayVisible(), toggleOverlay(), zoom() (tests) }
  function attach(o) {
    var video = o.video;
    var zoom = o.zoom || pageZoom;
    var g = null; // { mode: 'wait'|'scroll'|'held'|'ignore', x0, y0, x, y, at, img, zoom, dx, dy }
    var holdTimer = null;
    var flushTimer = null;

    function stopHold() { if (holdTimer !== null) { root.clearTimeout(holdTimer); holdTimer = null; } }

    function flush() {
      if (flushTimer !== null) { root.clearTimeout(flushTimer); flushTimer = null; }
      if (!g || g.mode !== 'scroll' || (g.dx === 0 && g.dy === 0)) { return; }
      o.send({ kind: 'scroll', x: g.at.x, y: g.at.y, dx: g.dx / g.img.scale, dy: g.dy / g.img.scale });
      g.dx = 0; g.dy = 0;
    }

    function ignore() { flush(); stopHold(); g = { mode: 'ignore' }; }

    function onStart(ev) {
      if (!o.enabled()) { g = null; return; }
      if (ev.touches.length !== 1) { ignore(); return; }
      var t = ev.touches[0];
      var box = video.getBoundingClientRect();
      var img = imageRect(box, video.videoWidth, video.videoHeight);
      stopHold();
      if (!img) { g = { mode: 'ignore' }; return; }
      g = { mode: 'wait', x0: t.clientX, y0: t.clientY, x: t.clientX, y: t.clientY,
        at: fraction(img, t.clientX, t.clientY), img: img, zoom: zoom(), dx: 0, dy: 0 };
      var corner = inCorner(box, t.clientX, t.clientY);
      holdTimer = root.setTimeout(function () {
        holdTimer = null;
        if (!g || g.mode !== 'wait') { return; }
        g.mode = 'held';
        if (corner && !o.overlayVisible()) { o.toggleOverlay(); }
      }, HOLD_MS);
    }

    function onMove(ev) {
      if (!g || g.mode === 'ignore' || g.mode === 'held') { return; }
      if (ev.touches.length !== 1) { ignore(); return; }
      var t = ev.touches[0];
      if (g.mode === 'wait') {
        var mx = (t.clientX - g.x0) * g.zoom, my = (t.clientY - g.y0) * g.zoom;
        if (mx * mx + my * my < SLOP * SLOP) { return; }
        stopHold();
        if (g.zoom > ZOOMED || !g.at) { g.mode = 'ignore'; return; } // Safari pans the zoomed page
        g.mode = 'scroll';
      }
      if (ev.cancelable !== false) { ev.preventDefault(); }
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
        else if (g.at && o.enabled()) { o.send({ kind: 'tap', x: g.at.x, y: g.at.y, dx: 0, dy: 0 }); }
      }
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
