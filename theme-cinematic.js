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

  /* Foreground set-pieces for the premium themes. They sit above the colour
     wash but below the drifting particles, so each theme gets a recognisable
     silhouette as well as a palette. */
  // Two logarithmic spiral arms for the Galaxy theme (viewBox -100..100).
  function spiral() {
    var out = '', arm, th, pts, rr, a, strokes = [[16, '#7b5cff', .16, ''], [7, '#c4b5fd', .34, ''], [1.6, '#ffffff', .9, ' stroke-dasharray="1 5"'], [1.2, '#22d3ee', .7, ' stroke-dasharray="1 9"']];
    for (arm = 0; arm < 2; arm++) {
      pts = '';
      for (th = 0; th <= 12.6; th += .25) {
        rr = 3 * Math.exp(.23 * th); a = th + arm * Math.PI;
        pts += (pts ? ' L' : 'M') + f(rr * Math.cos(a)) + ' ' + f(rr * Math.sin(a));
      }
      strokes.forEach(function (s) {
        out += '<path d="' + pts + '" fill="none" stroke="' + s[1] + '" stroke-opacity="' + s[2] + '" stroke-width="' + s[0] + '" stroke-linecap="round"' + s[3] + '/>';
      });
    }
    return '<svg viewBox="-100 -100 200 200">' + out + '</svg>';
  }

  function premiumScene(t) {
    var html = '', i, s;
    if (t === 'aurora') {
      // moon + reflection, three mountain ridges, a pine line, shooting star, twinkling stars, snow
      s = '';
      for (i = 0; i < 26; i++) s += '<b style="left:' + f(r(2, 98)) + '%;top:' + f(r(2, 46)) + '%;--s:' + f(r(1, 2.6)) + 'px;--d:' + f(r(2.5, 6)) + 's;--dl:-' + f(r(0, 6)) + 's"></b>';
      html = '<div class="pm pm-aurora"><span class="pm-stars">' + s + '</span><i class="pm-moon"></i><i class="pm-halo"></i><i class="pm-shoot"></i>' +
        '<i class="pm-ridge r3"></i><i class="pm-ridge r2"></i><i class="pm-ridge"></i><i class="pm-lake"></i><i class="pm-snow"></i><i class="pm-snow s2"></i></div>';
    } else if (t === 'lava') {
      html = '<div class="pm pm-lava"><i class="pm-volcano v2"></i><i class="pm-volcano"></i><i class="pm-plume"></i><i class="pm-plume p2"></i>' +
        '<i class="pm-crater"></i><i class="pm-flow"></i><i class="pm-flow f2"></i><i class="pm-flow f3"></i><i class="pm-spark"></i><i class="pm-ash"></i><i class="pm-heat"></i></div>';
    } else if (t === 'galaxy') {
      s = '';
      for (i = 0; i < 5; i++) s += '<i class="pm-star4" style="left:' + f(r(6, 90)) + '%;top:' + f(r(6, 60)) + '%;--s:' + f(r(10, 20)) + 'px;--d:' + f(r(3, 6)) + 's;--dl:-' + f(r(0, 5)) + 's"></i>';
      html = '<div class="pm pm-galaxy"><i class="pm-arm">' + spiral() + '</i><i class="pm-core"></i><i class="pm-planet"></i><i class="pm-ring"></i><i class="pm-moon2"></i><i class="pm-comet"></i><i class="pm-comet c2"></i>' +
        '<i class="pm-belt"></i>' + s + '</div>';
    } else if (t === 'sakura') {
      html = '<div class="pm pm-sakura"><i class="pm-moon"></i><i class="pm-fuji"></i><i class="pm-torii"></i><i class="pm-branch"></i><i class="pm-branch b2"></i>' +
        '<i class="pm-lantern l1"></i><i class="pm-lantern l2"></i><i class="pm-lantern l3"></i><i class="pm-koi"></i><i class="pm-ripple"></i><i class="pm-ripple r2"></i></div>';
    } else if (t === 'matrix') {
      var cols = '', G = '01アイウエオカキクケコサシスセソ', k, tail;
      for (i = 0; i < (lite ? 9 : 14); i++) {
        tail = '';
        for (k = 0; k < 7; k++) tail += G.charAt((R() * G.length) | 0) + '<br>';
        cols += '<i style="--x:' + (3 + i * 7) + '%;--d:' + f(r(5, 10)) + 's;--dl:-' + f(r(0, 9)) + 's;--fs:' + (11 + (i % 3) * 2) + 'px"><u>' + tail + '</u></i>';
      }
      html = '<div class="pm pm-matrix"><span class="pm-code">' + cols + '</span><i class="pm-grid"></i><i class="pm-scan"></i><i class="pm-hud h1"></i><i class="pm-hud h2"></i><i class="pm-hud h3"></i><i class="pm-glitch"></i></div>';
    } else if (t === 'storm') {
      html = '<div class="pm pm-storm"><i class="pm-cloud c1"></i><i class="pm-cloud c2"></i><i class="pm-cloud c3"></i><i class="pm-bolt"></i><i class="pm-bolt b2"></i><i class="pm-flash"></i>' +
        '<i class="pm-rain"></i><i class="pm-rain r2"></i><i class="pm-sea"></i><i class="pm-splash"></i><i class="pm-lighthouse"></i><i class="pm-beam"></i></div>';
    }
    return ['pm', html];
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
      case 'aurora': return [
        aurora(),
        ['f', '<div class="f"></div>'],
        ['e', '<div class="e"></div>'],
        ['h', '<div class="h lx" style="--k:2"></div>'],
        pines('g', 12, 90, 170, '#021214', 22, 5),
        premiumScene('aurora')
      ];
      case 'lava': return [
        ['d', '<div class="d"></div>'],
        flames('e', 10, 65, 155, '#ffb347', '#ff5a2d', '#7a1030', 5),
        flames('g', 7, 36, 95, '#fff0a8', '#ff9a3d', '#ff4f2d', 10),
        ['f', '<div class="f"></div>'],
        premiumScene('lava')
      ];
      case 'galaxy': return [
        ['d', '<div class="d lx" style="--k:3"></div>'],
        ['e', '<div class="e"></div>'],
        ['f', '<div class="f lx" style="--k:7"></div>'],
        ['h', '<div class="h lx" style="--k:5"></div>'],
        premiumScene('galaxy')
      ];
      case 'sakura': return [
        pines('d', 8, 85, 180, '#2a0c1c', 30, 4),
        ['e', '<div class="e"></div>'],
        ['f', '<div class="f"></div>'],
        premiumScene('sakura')
      ];
      case 'matrix': return [
        ['d', '<div class="d"></div>'],
        ['f', '<div class="f"></div>'],
        premiumScene('matrix')
      ];
      case 'storm': return [
        ['d', '<div class="d"></div>'],
        ['e', '<div class="e"></div>'],
        wave('g', 170, 70, 26, 200, '#0b2a4d', 12, false, .75, 5, 9),
        ['f', '<div class="f"></div>'],
        premiumScene('storm')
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
    if (t === 'aurora') {                              // jagged polar ridge
      d = 'M0 ' + H + ' V90'; for (x = 0; x < W; x += 80) d += ' L' + (x + 40) + ' ' + ((r(30, 70)) | 0) + ' L' + (x + 80) + ' 92';
      return d + ' V' + H + ' H0Z';
    }
    if (t === 'lava') {                                // molten drips
      d = 'M0 ' + H + ' V70'; for (x = 0; x < W; x += 100) { var dp = (r(95, 140)) | 0; d += ' C' + (x + 20) + ' 70 ' + (x + 20) + ' ' + dp + ' ' + (x + 50) + ' ' + dp + ' S' + (x + 80) + ' 70 ' + (x + 100) + ' 70'; }
      return d + ' V' + H + ' H0Z';
    }
    if (t === 'galaxy') {                              // big slow orbital arc
      return 'M0 ' + H + ' V100 Q' + (W / 2) + ' 10 ' + W + ' 100 V' + H + ' H0Z';
    }
    if (t === 'sakura') {                              // scalloped petals
      d = 'M0 ' + H + ' V100'; for (x = 0; x < W; x += 80) d += ' Q' + (x + 20) + ' 40 ' + (x + 40) + ' 70 Q' + (x + 60) + ' 40 ' + (x + 80) + ' 100';
      return d + ' V' + H + ' H0Z';
    }
    if (t === 'storm') {                               // crashing whitecaps
      d = 'M0 ' + H + ' V100'; for (x = 0; x < W; x += 120) d += ' Q' + (x + 50) + ' 10 ' + (x + 80) + ' 60 Q' + (x + 70) + ' 80 ' + (x + 120) + ' 100';
      return d + ' V' + H + ' H0Z';
    }
    if (t === 'matrix') {
      d = 'M0 ' + H + ' V72';
      for (x = 0; x < W; x += 40) d += ' V' + ((r(48, 118)) | 0) + ' H' + (x + 40);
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
  var previewId = null;                                  // theme being previewed (not owned yet)
  function go(t) {
    var thx = document.getElementById('thx'), w = document.getElementById('thxw');
    clearTimeout(wipeTimer);                              // a newer request cancels a pending swap
    if (body.dataset.t === t && thx && thx.firstChild) { if (w) w.classList.remove('go'); return; }
    if (!body.dataset.t || calm()) { body.dataset.t = t; build(t); watchFps(); return; }
    wipe(t, function () {
      // Swap on a frame boundary so DOM work never lands mid-paint, with a
      // timeout fallback for throttled/background tabs where rAF can stall.
      var done = false;
      function swap() { if (done) return; done = true; body.dataset.t = t; build(t); watchFps(); }
      requestAnimationFrame(swap); setTimeout(swap, 120);
    });
  }
  function apply() {
    var st = (typeof S !== 'undefined') ? S : null;
    go(previewId || (st && st.x && st.x.t) || 'cosmic');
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

  /* ---------- adaptive smoothness ----------
     Measures real frame rate for a few seconds after every scene change. Fast
     devices keep everything. If a phone struggles, it steps down in tiers:
     eco (no travelling border light, no parallax, SMIL aurora paused, lightest
     extras hidden), then lite. Nothing is removed for devices that can handle it. */
  var fpsRun = 0;
  function watchFps() {
    var run = ++fpsRun, frames = 0, start = 0, last = 0, worst = 0;
    function tick(now) {
      if (run !== fpsRun || document.hidden) return;
      if (!start) start = last = now;
      var dt = now - last; last = now; if (dt > worst) worst = dt;
      frames++;
      if (now - start < 3000) return requestAnimationFrame(tick);
      var fps = frames / ((now - start) / 1000);
      if (fps < 30) doc.classList.add('thx-eco', 'thx-lite');
      else if (fps < 48) doc.classList.add('thx-eco');
      if (doc.classList.contains('thx-eco')) {
        var a = document.querySelectorAll('#thx svg');
        for (var i = 0; i < a.length; i++) if (a[i].pauseAnimations && a[i].querySelector('animate')) { try { a[i].pauseAnimations(); } catch (e) {} }
      }
    }
    setTimeout(function () { requestAnimationFrame(tick); }, 1700); // skip the wipe itself
  }

  /* ---------- buy flow: live preview + confirmation ---------- */
  var INFO = {
    cosmic: ['Cosmic', 'Aurora skies, a ringed planet and drifting stars.'],
    ocean:  ['Ocean',  'Rolling waves, glowing light and fish swimming by.'],
    sunset: ['Sunset', 'A burning horizon with flickering flames and embers.'],
    forest: ['Forest', 'Swaying pines, light rays and fireflies.'],
    neon:   ['Neon',   'A synthwave skyline, laser beams and a glowing horizon.'],
    candy:  ['Candy',  'Ribbon waves, sprinkles and a spinning lollipop swirl.'],
    aurora: ['Aurora', 'Rippling light curtains, a mirror lake, snowy peaks and a shooting star.'],
    lava:   ['Lava',   'An erupting volcano, glowing lava rivers, flying sparks and drifting ash.'],
    galaxy: ['Galaxy', 'A spiral galaxy, a ringed planet with a moon, comets and twinkling stars.'],
    sakura: ['Sakura', 'Fuji at twilight, a torii gate, glowing lanterns, koi and falling petals.'],
    matrix: ['Matrix', 'Streaming code columns, a radar grid, HUD frames and glitch pulses.'],
    storm:  ['Storm',  'Thunderheads, forked lightning, rolling sea and a lighthouse beam.']
  };
  var origSetTh = window.setTh, sheet = null, lastFocus = null;

  function themeRow(id) {
    if (typeof TH === 'undefined') return null;
    for (var i = 0; i < TH.length; i++) if (TH[i][0] === id) return TH[i];
    return null;
  }
  function owned(id) { return typeof S !== 'undefined' && S && S.x && S.x.th && S.x.th.indexOf(id) > -1; }

  function closePreview(revert) {
    if (!sheet) return;
    var sh = sheet; sheet = null; previewId = null;
    sh.classList.remove('on');
    setTimeout(function () { if (sh.parentNode) sh.parentNode.removeChild(sh); }, 380);
    document.removeEventListener('keydown', onKey, true);
    if (revert) apply();                                   // go back to the theme they actually own
    if (lastFocus && lastFocus.focus) { try { lastFocus.focus(); } catch (e) {} }
  }
  function onKey(e) { if (e.key === 'Escape') { e.stopPropagation(); closePreview(true); } }

  function openPreview(id) {
    var row = themeRow(id); if (!row) return origSetTh(id);
    var price = row[2], coins = (typeof S !== 'undefined' && S) ? S.coins : 0, info = INFO[id] || [row[1], ''];
    if (sheet) closePreview(false);
    lastFocus = document.activeElement;
    previewId = id; apply();                               // whole UI re-skins live behind the panel

    var after = coins - price, can = after >= 0;
    sheet = document.createElement('div');
    sheet.id = 'thbuy'; sheet.setAttribute('role', 'dialog'); sheet.setAttribute('aria-modal', 'true'); sheet.setAttribute('aria-label', 'Preview ' + info[0] + ' theme');
    sheet.innerHTML =
      '<div class="thb-catch"></div>' +
      '<div class="thb-card">' +
        '<button class="thb-grab" type="button" aria-label="Hide or show panel"><i></i></button>' +
        '<div class="thb-tag">Previewing live</div>' +
        '<h3>' + info[0] + ' theme</h3>' +
        '<p class="thb-desc">' + info[1] + '</p>' +
        '<div class="thb-bal"><span>Price <b>🪙 ' + price + '</b></span><span>You have <b>🪙 ' + coins + '</b></span><span>' +
          (can ? 'After <b>🪙 ' + after + '</b>' : '<b class="thb-need">Need ' + (-after) + ' more</b>') + '</span></div>' +
        '<button class="btn yellow thb-buy" type="button"' + (can ? '' : ' disabled') + '>' + (can ? 'Buy for 🪙 ' + price : 'Not enough coins') + '</button>' +
        '<button class="thb-cancel" type="button">Not now</button>' +
        '<button class="thb-peek" type="button">👁 Full view</button>' +
      '</div>';
    document.body.appendChild(sheet);
    void sheet.offsetWidth; sheet.classList.add('on');

    var card = sheet.querySelector('.thb-card');
    function toggle() { sheet.classList.toggle('peek'); }
    sheet.querySelector('.thb-grab').onclick = toggle;
    sheet.querySelector('.thb-peek').onclick = toggle;
    sheet.querySelector('.thb-catch').onclick = toggle;
    sheet.querySelector('.thb-cancel').onclick = function () { closePreview(true); };
    var buy = sheet.querySelector('.thb-buy');
    buy.onclick = function () {
      if (buy.disabled) return; buy.disabled = true;
      var ok = false;
      try {
        origSetTh(id); ok = owned(id);
        // The cinematic preview captured the game's setTh before the cloud
        // bridge wrapped it, so this purchase path must mirror explicitly.
        if (ok && window.RVCloud && window.RVCloud.recordPurchase) window.RVCloud.recordPurchase('theme', id);
      } catch (e) {}
      if (ok) {
        closePreview(false);                               // already showing the new theme, nothing to revert
        try { burst(innerWidth / 2, innerHeight * .55, 40); } catch (e) {}
      } else { buy.disabled = false; closePreview(true); }
    };
    document.addEventListener('keydown', onKey, true);
    setTimeout(function () { var c = sheet && sheet.querySelector('.thb-cancel'); if (c) c.focus({ preventScroll: true }); }, 60);
  }

  // Owned themes switch straight away; locked ones go through preview + confirm.
  window.setTh = function (id) {
    if (owned(id)) { closePreview(false); return origSetTh(id); }
    openPreview(id);
  };

  /* ---------- the page may already have a theme running: upgrade it in place ---------- */
  if (body.dataset.t && document.getElementById('thx')) build(body.dataset.t);
})();
