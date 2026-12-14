/* Revuzz - cinematic themes (engine)
 *
 * Loads after the game. It keeps the game's existing theme scenes and adds:
 *   - extra scene layers per theme (waves, flames, pines, skyline, aurora...)
 *   - a themed "wipe" when you switch themes (swap happens while covered)
 *   - a gentle parallax that follows the pointer / device tilt
 *   - pause-when-hidden and a lite mode for low-power phones
 * It replaces only two globals: thxBuild() and applyTheme(). Nothing else
 * in the game is touched, so removing this file restores the old behaviour.
 */
(function () {
  'use strict';
  if (window.__thxCinematic) return;
  window.__thxCinematic = true;

  var R = Math.random, doc = document.documentElement, body = document.body;
  var origBuild = window.thxBuild;

  var lite = (navigator.hardwareConcurrency && navigator.hardwareConcurrency <= 4) ||
             (navigator.deviceMemory && navigator.deviceMemory <= 2);
  if (lite) doc.classList.add('thx-lite');

  function calm() {
    return !!(window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches) ||
           body.classList.contains('rm');
  }
  function r(a, b) { return a + R() * (b - a); }
  function f(n) { return n.toFixed(1); }

  /* ---------- shape generators ---------- */

  // Smooth sine-like wave; w must be a multiple of per so it tiles seamlessly.
  function wavePath(w, h, base, amp, per) {
    var d = 'M0 ' + base + ' Q' + (per / 4) + ' ' + (base - amp) + ' ' + (per / 2) + ' ' + base;
    for (var x = per; x <= w + 0.1; x += per / 2) d += ' T' + x + ' ' + base;
    return d + ' V' + h + ' H0Z';
  }
  function wave(cls, h, base, amp, per, fill, dur, rev, op, bob, k) {
    return [cls, '<div class="' + cls + ' wv lx" style="height:' + h + 'px;--dur:' + dur + 's;--dir:' + (rev ? 'reverse' : 'normal') +
      ';--bob:' + bob + 's;--bd:-' + f(r(0, 6)) + 's;opacity:' + op + ';--k:' + k + '"><svg viewBox="0 0 800 ' + h +
      '" preserveAspectRatio="none"><path d="' + wavePath(800, h, base, amp, per) + '" fill="' + fill + '"/></svg></div>'];
  }

  // Row of flame tongues along the bottom (viewBox 1000 x 220, stretched).
  function flames(cls, n, hMin, hMax, c0, c1, c2, k) {
    var id = 'fg' + cls, out = '', i, w = 600 / n;
    for (i = 0; i < n; i++) {
      var cx = (i + .5) * w + r(-w * .25, w * .25), ww = w * r(1.5, 2.2), h = r(hMin, hMax), lean = r(-w * .35, w * .35), y = 220;
      out += '<path d="M' + f(cx - ww / 2) + ' ' + y + ' C' + f(cx - ww * .5) + ' ' + f(y - h * .35) + ' ' + f(cx - ww * .1) + ' ' + f(y - h * .5) + ' ' + f(cx + lean) + ' ' + f(y - h) +
        ' C' + f(cx + ww * .12) + ' ' + f(y - h * .52) + ' ' + f(cx + ww * .5) + ' ' + f(y - h * .35) + ' ' + f(cx + ww / 2) + ' ' + y + 'Z" style="--d:' + f(r(1.2, 2.2)) + 's;--dl:-' + f(r(0, 2)) + 's"/>';
    }
    return [cls, '<div class="' + cls + ' fire lx" style="--k:' + k + '"><svg viewBox="0 0 600 220" preserveAspectRatio="none"><defs><linearGradient id="' + id +
      '" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="' + c0 + '"/><stop offset=".45" stop-color="' + c1 + '"/><stop offset="1" stop-color="' + c2 +
      '"/></linearGradient></defs><g fill="url(#' + id + ')">' + out + '</g></svg></div>'];
  }

  // Pine-tree line (viewBox 1000 x 300, anchored bottom-centre).
  function pines(cls, n, hMin, hMax, fill, hVh, k) {
    var out = '', i;
    for (i = 0; i < n; i++) {
      var x = (i + .5) * (1000 / n) + r(-18, 18), h = r(hMin, hMax), w = h * r(.34, .46), y = 300, t, g = '';
      g += '<rect x="' + f(x - 3) + '" y="' + (y - 10) + '" width="6" height="12"/>';
      for (t = 0; t < 4; t++) {
        var ty = y - 8 - t * h * .22, tw = w * (1 - t * .2);
        g += '<path d="M' + f(x - tw / 2) + ' ' + f(ty) + ' L' + f(x) + ' ' + f(ty - h * .42) + ' L' + f(x + tw / 2) + ' ' + f(ty) + 'Z"/>';
      }
      out += '<g style="--d:' + f(r(4.5, 8)) + 's;--dl:-' + f(r(0, 6)) + 's">' + g + '</g>';
    }
    return [cls, '<div class="' + cls + ' tr lx" style="height:' + hVh + '%;--k:' + k + '"><svg viewBox="0 0 1000 300" preserveAspectRatio="xMidYMax slice"><g fill="' + fill + '" style="animation:none">' + out + '</g></svg></div>'];
  }

  // Neon skyline with flickering windows (viewBox 1000 x 200).
  function skyline() {
    var x = 0, out = '', wins = '', i = 0;
    while (x < 1000) {
      var w = r(34, 78), h = r(50, 170), cols = Math.max(2, (w / 14) | 0), rows = Math.max(2, (h / 18) | 0), c, rw;
      out += '<rect x="' + f(x) + '" y="' + f(200 - h) + '" width="' + f(w) + '" height="' + f(h) + '"/>';
      for (rw = 0; rw < rows; rw++) for (c = 0; c < cols; c++) {
        if (R() < .42) {
          var col = ['#22d3ee', '#ff4f8b', '#ffe25a'][(R() * 3) | 0];
          wins += '<rect class="wn" x="' + f(x + 6 + c * ((w - 12) / cols)) + '" y="' + f(200 - h + 8 + rw * 17) + '" width="4" height="6" fill="' + col +
            '" style="--d:' + f(r(2.5, 7)) + 's;--dl:-' + f(r(0, 6)) + 's"/>';
        }
      }
      x += w + r(2, 10); i++;
    }
    return ['d', '<div class="d lx" style="--k:3"><svg viewBox="0 0 1000 200" preserveAspectRatio="xMidYMax slice"><g fill="#0a0120" stroke="#ff4f8b" stroke-opacity=".55" stroke-width="1.2" vector-effect="non-scaling-stroke">' +
      out + '</g>' + wins + '</svg></div>'];
  }

  // Aurora ribbons: SMIL morphs the path so it ripples like a curtain.
  function aurora() {
    function p(s) {
      var y = [r(60, 140), r(40, 140), r(60, 140), r(40, 140), r(60, 140)], d = 'M0 ' + f(y[0]), i;
      for (i = 1; i < 5; i++) d += ' C' + f((i - .6) * 250) + ' ' + f(y[i - 1]) + ' ' + f((i - .4) * 250) + ' ' + f(y[i]) + ' ' + (i * 250) + ' ' + f(y[i]);
      return d;
    }
    function ribbon(stroke, wdt, op) {
      var a = p(), b = p(), c = p();
      return '<path fill="none" stroke="' + stroke + '" stroke-width="' + wdt + '" stroke-opacity="' + op + '" stroke-linecap="round" d="' + a + '"><animate attributeName="d" dur="' + f(r(13, 20)) +
        's" repeatCount="indefinite" calcMode="spline" keySplines=".45 0 .55 1;.45 0 .55 1" values="' + a + ';' + b + ';' + a + '"/></path>';
    }
    var s = '';
    [['#4ade80', 90, .05], ['#4ade80', 50, .08], ['#a7f3d0', 18, .16], ['#7b5cff', 110, .05], ['#22d3ee', 60, .08], ['#c4b5fd', 20, .14]].forEach(function (x) { s += ribbon(x[0], x[1], x[2]); });
    return ['d', '<div class="d lx" style="--k:4"><svg viewBox="0 0 1000 220" preserveAspectRatio="none">' + s + '</svg></div>'];
  }

  function fishSvg(c1, c2) {
    return '<svg viewBox="0 0 34 20"><path d="M0 10Q9 0 22 10Q9 20 0 10Z" fill="' + c1 + '"/><path d="M20 10L33 2V18Z" fill="' + c2 + '"/><circle cx="6" cy="8.5" r="1.2" fill="#02101f"/></svg>';
  }
  function fishSchool() {
    var s = '', i, spec = [['#8fe9ff', '#22d3ee'], ['#ffc49a', '#ff8a3d'], ['#b3f0ff', '#4cc9f0'], ['#8fe9ff', '#22d3ee'], ['#d6f5ff', '#7dd3fc']];
    for (i = 0; i < (lite ? 2 : 5); i++) {
      s += '<div class="fish' + (i % 2 ? ' rv' : '') + '" style="top:' + f(r(18, 70)) + '%;--d:' + f(r(34, 60)) + 's;--dl:-' + f(r(0, 40)) + 's;--s:' + (16 + (i % 3) * 7) + 'px;opacity:' + f(r(.35, .6)) + '">' + fishSvg(spec[i][0], spec[i][1]) + '</div>';
    }
    return ['g', '<div class="g">' + s + '</div>'];
  }

  /* ---------- per-theme extra layers ---------- */
  function layers(t) {
    switch (t) {
      case 'ocean': return [
        wave('d', 260, 110, 30, 400, '#0b6b8a', 34, false, .30, 9, 4),
        wave('e', 200, 90, 24, 200, '#22d3ee', 22, true, .18, 7, 7),
        wave('f', 130, 60, 18, 200, '#031f35', 15, false, .60, 6, 11),
        fishSchool(),
        ['h', '<div class="h lx" style="--k:2"></div>']
      ];
      case 'sunset': return [
        ['d', '<div class="d"></div>'],
        ['f', '<div class="f"></div>'],
        flames('e', 10, 70, 170, '#ffb347', '#ff5a2d', '#7a1030', 6),
        flames('g', 7, 40, 110, '#fff0a8', '#ff9a3d', '#ff4f2d', 10)
      ];
      case 'forest': return [
        ['f', '<div class="f"></div>'],
        pines('d', 14, 120, 210, '#06241a', 34, 4),
        pines('e', 9, 150, 270, '#031a11', 26, 9)
      ];
      case 'neon': return [
        skyline(),
        ['e', '<div class="e"></div>'],
        ['f', '<div class="f"></div>']
      ];
      case 'cosmic': return [
        aurora(),
        ['f', '<div class="f"></div>'],
        ['e', '<div class="e lx" style="--k:8"></div>']
      ];
      case 'candy': return [
        ['e', '<div class="e"></div>'],
        wave('d', 240, 100, 30, 200, '#ff8abf', 30, false, .30, 8, 4),
        wave('f', 190, 90, 26, 400, '#fff0f7', 24, true, .20, 7, 7),
        wave('g', 130, 62, 20, 200, '#ffe27a', 17, false, .22, 6, 11)
      ];
    }
    return [];
  }

  /* ---------- scene builder (wraps the game's own) ---------- */
  function build(t) {
    if (typeof origBuild === 'function') origBuild(t);
    var el = document.getElementById('thx');
    if (!el) return;
    var p = el.querySelector('.p'), html = '', box = document.createElement('div');
    layers(t).forEach(function (l) { html += l[1]; });
    box.innerHTML = html;
    while (box.firstChild) el.insertBefore(box.firstChild, p || null);
    el.classList.remove('enter'); void el.offsetWidth; el.classList.add('enter');
  }
  window.thxBuild = build;

  /* ---------- theme-change wipe ---------- */
  function ensureWipe() {
    var w = document.getElementById('thxw');
    if (!w) { w = document.createElement('div'); w.id = 'thxw'; w.setAttribute('aria-hidden', 'true'); document.body.appendChild(w); }
    return w;
  }
  function edgePath(t) {
    var W = 1200, H = 150, d, x, i;
    if (t === 'ocean') return wavePath(W, H, 75, 30, 300);
    if (t === 'forest') return wavePath(W, H, 80, 14, 600);
    if (t === 'cosmic') return wavePath(W, H, 80, 18, 400);
    if (t === 'candy') {
      d = 'M0 ' + H + ' V110'; for (x = 0; x < W; x += 100) d += ' Q' + (x + 50) + ' 30 ' + (x + 100) + ' 110';
      return d + ' V' + H + ' H0Z';
    }
    if (t === 'neon') {
      d = 'M0 ' + H + ' V90'; for (x = 0; x < W; x += 60) d += ' V' + ((r(40, 120)) | 0) + ' H' + (x + 60);
      return d + ' V' + H + ' H0Z';
    }
    // sunset: flame tongues
    d = 'M0 ' + H + ' V130'; var n = 10, w = W / n;
    for (i = 0; i < n; i++) {
      var x0 = i * w, tip = r(8, 60);
      d += ' C' + f(x0 + w * .1) + ' 100 ' + f(x0 + w * .3) + ' ' + f(tip + 40) + ' ' + f(x0 + w * r(.35, .65)) + ' ' + f(tip) + ' C' + f(x0 + w * .72) + ' ' + f(tip + 40) + ' ' + f(x0 + w * .92) + ' 100 ' + f(x0 + w) + ' 130';
    }
    return d + ' V' + H + ' H0Z';
  }
  function edge(t, pos) {
    var fire = t === 'sunset', path = edgePath(t);
    return '<svg class="ed ' + pos + '" viewBox="0 0 1200 150" preserveAspectRatio="none">' +
      (fire ? '<defs><linearGradient id="thxg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffe27a"/><stop offset=".4" stop-color="#ff8a3d"/><stop offset="1" stop-color="#c23a56"/></linearGradient></defs>' : '') +
      '<path' + (fire ? ' class="fl2"' : '') + ' d="' + path + '"/></svg>';
  }
  var wipeTimer = 0;
  function wipe(t, swap) {
    var w = ensureWipe();
    clearTimeout(wipeTimer);
    w.classList.remove('go'); void w.offsetWidth;
    w.setAttribute('data-w', t);
    w.innerHTML = edge(t, 't') + '<div class="bd"></div>' + edge(t, 'b');
    w.classList.add('go');
    wipeTimer = setTimeout(swap, 750);               // screen is fully covered here
    w.onanimationend = function () { w.classList.remove('go'); w.innerHTML = ''; };
  }

  /* ---------- applyTheme (replaces the game's fade-swap) ---------- */
  function apply() {
    var st = (typeof S !== 'undefined') ? S : null, t = (st && st.x && st.x.t) || 'cosmic', thx = document.getElementById('thx');
    if (body.dataset.t === t && thx && thx.firstChild) return;
    if (!body.dataset.t || calm()) { body.dataset.t = t; build(t); return; }
    wipe(t, function () { body.dataset.t = t; build(t); });
  }
  window.applyTheme = apply;

  /* ---------- parallax: pointer on desktop, tilt on phones that allow it ---------- */
  var tx = 0, ty = 0, cx = 0, cy = 0, raf = 0;
  function loop() {
    cx += (tx - cx) * .06; cy += (ty - cy) * .06;
    var el = document.getElementById('thx');
    if (el) { el.style.setProperty('--px', cx.toFixed(3)); el.style.setProperty('--py', cy.toFixed(3)); }
    raf = (Math.abs(tx - cx) + Math.abs(ty - cy) > .002) ? requestAnimationFrame(loop) : 0;
  }
  function kick() { if (!raf) raf = requestAnimationFrame(loop); }
  if (!lite) {
    addEventListener('pointermove', function (e) {
      if (e.pointerType === 'touch') return;
      tx = (e.clientX / innerWidth - .5) * 2; ty = (e.clientY / innerHeight - .5) * 2; kick();
    }, { passive: true });
    addEventListener('deviceorientation', function (e) {
      if (e.gamma == null) return;
      tx = Math.max(-1, Math.min(1, e.gamma / 30)); ty = Math.max(-1, Math.min(1, (e.beta - 45) / 40)); kick();
    }, { passive: true });
  }

  /* ---------- pause while hidden ---------- */
  document.addEventListener('visibilitychange', function () { doc.classList.toggle('thx-pause', document.hidden); });

  /* ---------- the page may already have a theme running: upgrade it in place ---------- */
  if (body.dataset.t && document.getElementById('thx')) build(body.dataset.t);
})();
