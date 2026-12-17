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


  /* ---------- Crystal Cavern pieces ---------- */
  var CR_TONES = [['#f5d0fe', '#c026d3', '#7e22ce'], ['#a5f3fc', '#0891b2', '#155e75'], ['#ddd6fe', '#7c3aed', '#4c1d95'], ['#fbcfe8', '#db2777', '#831843']];
  // Faceted crystal clusters (viewBox 1000 x 300, anchored bottom). Static SVG: only the layer breathes.
  function crystals(cls, n, hMin, hMax, k) {
    var defs = '', body = '', list = [], i;
    CR_TONES.forEach(function (t, j) {
      defs += '<linearGradient id="' + cls + 'cl' + j + '" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="' + t[0] + '"/><stop offset="1" stop-color="' + t[1] + '"/></linearGradient>' +
        '<linearGradient id="' + cls + 'cd' + j + '" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="' + t[1] + '"/><stop offset="1" stop-color="' + t[2] + '"/></linearGradient>';
    });
    for (i = 0; i < n; i++) {
      var h = r(hMin, hMax) * (i % 4 === 0 ? 1.3 : 1), w = h * r(.2, .3) + 14;
      list.push([(i + .5) * (1000 / n) + r(-30, 30), h, w, r(-w * .3, w * .3), (R() * 4) | 0]);
    }
    list.sort(function (a, b) { return b[1] - a[1]; });
    list.forEach(function (c) {
      var x = c[0], h = c[1], w = c[2], ln = c[3], j = c[4], s = 300 - h * .7, tx = x + ln, ty = 300 - h, cx = x + ln * .3, cy = s + h * .05, bx = x + ln * .1;
      body += '<path d="M' + f(x - w / 2) + ' 300 L' + f(x - w / 2) + ' ' + f(s) + ' L' + f(tx) + ' ' + f(ty) + ' L' + f(cx) + ' ' + f(cy) + ' L' + f(bx) + ' 300Z" fill="url(#' + cls + 'cl' + j + ')"/>' +
        '<path d="M' + f(bx) + ' 300 L' + f(cx) + ' ' + f(cy) + ' L' + f(tx) + ' ' + f(ty) + ' L' + f(x + w / 2) + ' ' + f(s) + ' L' + f(x + w / 2) + ' 300Z" fill="url(#' + cls + 'cd' + j + ')"/>' +
        '<path d="M' + f(x - w / 2) + ' ' + f(s) + ' L' + f(tx) + ' ' + f(ty) + ' L' + f(cx) + ' ' + f(cy) + '" fill="none" stroke="#fff" stroke-opacity=".55" stroke-width="1.1" vector-effect="non-scaling-stroke"/>';
    });
    return [cls, '<div class="' + cls + ' cr lx" style="--k:' + k + '"><svg viewBox="0 0 1000 300" preserveAspectRatio="xMidYMax slice"><defs>' + defs + '</defs>' + body + '</svg></div>'];
  }

  /* ---------- Clockwork pieces ---------- */
  var gid = 0;
  function gearPath(T, Ro) {
    var step = 2 * Math.PI / T, rr = Ro * .84, pts = [], i, hole = Ro * .56;
    for (i = 0; i < T; i++) {
      [[-.30, rr], [-.17, Ro], [.17, Ro], [.30, rr]].forEach(function (p) {
        var a = i * step + p[0] * step; pts.push(f(p[1] * Math.cos(a)) + ' ' + f(p[1] * Math.sin(a)));
      });
    }
    return 'M' + pts.join(' L') + 'Z M' + f(hole) + ' 0 A' + f(hole) + ' ' + f(hole) + ' 0 1 0 ' + f(-hole) + ' 0 A' + f(hole) + ' ' + f(hole) + ' 0 1 0 ' + f(hole) + ' 0Z';
  }
  function gearSvg(T, Ro, back) {
    var id = 'gg' + (gid++), hub = Ro * .2, sp = '', i, a;
    var c0 = back ? '#5e3d1a' : '#ffe2a0', c1 = back ? '#3a220c' : '#c8902f', c2 = back ? '#1f1206' : '#7a4f14';
    for (i = 0; i < 5; i++) {
      a = i * Math.PI * 2 / 5 + .3;
      sp += '<line x1="0" y1="0" x2="' + f(Ro * .6 * Math.cos(a)) + '" y2="' + f(Ro * .6 * Math.sin(a)) + '" stroke="url(#' + id + ')" stroke-width="' + f(Ro * .1) + '" stroke-linecap="round"/>';
    }
    return '<svg viewBox="' + f(-Ro - 2) + ' ' + f(-Ro - 2) + ' ' + f(2 * Ro + 4) + ' ' + f(2 * Ro + 4) + '"><defs><linearGradient id="' + id + '" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="' + c0 +
      '"/><stop offset=".55" stop-color="' + c1 + '"/><stop offset="1" stop-color="' + c2 + '"/></linearGradient></defs><path d="' + gearPath(T, Ro) + '" fill="url(#' + id + ')" fill-rule="evenodd" stroke="' +
      (back ? '#6b4420' : '#fff0c4') + '" stroke-opacity=".5"/>' + sp + '<circle r="' + f(hub) + '" fill="url(#' + id + ')" stroke="#3a220c" stroke-opacity=".6"/><circle r="' + f(hub * .4) + '" fill="#2a1808"/></svg>';
  }
  // A chain of meshing gears hanging off one screen corner. start=[x,y,R,teeth]; chain=[[R,teeth,angleDeg],...]
  function gearCluster(cls, corner, start, chain, back, k) {
    var gs = [start], prev = start, out = '';
    chain.forEach(function (c) {
      var d = (prev[2] + c[0]) * .93, a = c[2] * Math.PI / 180, g = [prev[0] + d * Math.cos(a), prev[1] + d * Math.sin(a), c[0], c[1]];
      gs.push(g); prev = g;
    });
    gs.forEach(function (g, i) {
      var Ro = g[2];
      out += '<div class="cw-g" style="left:' + f(g[0] - Ro) + 'px;top:' + f(g[1] - Ro) + 'px;width:' + f(2 * Ro) + 'px;height:' + f(2 * Ro) + 'px;--p:' + f((back ? 2.8 : 2) * g[3]) + 's;--dir:' + (i % 2 ? 'reverse' : 'normal') + '">' + gearSvg(g[3], Ro, back) + '</div>';
    });
    return [cls, '<div class="' + cls + ' cw-cl cw-' + corner + (back ? ' cl-back' : '') + ' lx" style="--k:' + k + '">' + out + '</div>'];
  }
  function clockFace() {
    var t = '', i;
    for (i = 0; i < 60; i++) {
      var a = i * Math.PI / 30, big = i % 5 === 0, r1 = big ? 72 : 80;
      t += '<line x1="' + f(100 + 86 * Math.sin(a)) + '" y1="' + f(100 - 86 * Math.cos(a)) + '" x2="' + f(100 + r1 * Math.sin(a)) + '" y2="' + f(100 - r1 * Math.cos(a)) +
        '" stroke="#ffe2a0" stroke-width="' + (big ? 2.4 : .8) + '" stroke-linecap="round"/>';
    }
    for (i = 0; i < 12; i++) {
      var b = i * Math.PI / 6;
      t += '<circle cx="' + f(100 + 62 * Math.sin(b)) + '" cy="' + f(100 - 62 * Math.cos(b)) + '" r="2.6" fill="#f5b942" fill-opacity=".7"/>';
    }
    return '<div class="cw-clk lx" style="--k:3"><svg viewBox="0 0 200 200"><circle cx="100" cy="100" r="97" fill="#2a1808" fill-opacity=".38" stroke="#f5b942" stroke-width="3"/><circle cx="100" cy="100" r="90" fill="none" stroke="#c8902f" stroke-width="1"/>' +
      t + '<circle cx="100" cy="100" r="44" fill="none" stroke="#c8902f" stroke-width=".8" stroke-dasharray="2 4"/></svg><i class="cw-ring"></i><i class="hh"></i><i class="hm"></i><i class="hs"></i><i class="hc"></i></div>';
  }
  function steam() {
    var s = '', i, v = [18, 50, 82], n = lite ? 4 : 8;
    for (i = 0; i < n; i++) s += '<i class="pm-steam" style="left:' + f(v[i % 3] + r(-3, 3)) + '%;--s:' + f(r(46, 84)) + 'px;--d:' + f(r(6, 9)) + 's;--dl:-' + f(r(0, 9)) + 's"></i>';
    return s;
  }
  // Custom particles for Crystal and Clockwork (the game's own ember / rain are replaced).
  function particles(t) {
    var n = lite ? 9 : 20, s = '', i;
    if (t === 'galaxy') {                              // Arcane: rising gold dust, drifting pages, twinkling sparks
      n = lite ? 10 : 22;
      for (i = 0; i < n; i++) {
        var gd = r(14, 28), gs = '--x:' + f(r(0, 96)) + '%;--t:' + f(r(4, 90)) + '%;--d:' + f(gd) + 's;--dl:-' + f(r(0, gd)) + 's;--dx:' + f(r(-70, 70)) + 'px;--s:';
        if (i % 6 === 0) s += '<i class="pgf" style="' + gs + f(r(9, 15)) + 'px"></i>';
        else if (i % 4 === 0) s += '<i class="spk" style="' + gs + f(r(8, 15)) + 'px"></i>';
        else s += '<i class="dust" style="' + gs + f(r(2, 5)) + 'px"></i>';
      }
      return s;
    }
    for (i = 0; i < n; i++) {
      var d = r(12, 24), st = '--x:' + f(r(0, 96)) + '%;--t:' + f(r(0, 90)) + '%;--d:' + f(d) + 's;--dl:-' + f(r(0, d)) + 's;--h:' + ((R() * 360) | 0) + ';--s:';
      if (t === 'lava') s += i % 3 === 0 ? '<i class="spk" style="' + st + f(r(9, 17)) + 'px"></i>' : '<i class="gem" style="' + st + f(r(5, 12)) + 'px"></i>';
      else s += i % 4 === 0 ? '<i class="tsp" style="' + st + f(r(2, 4)) + 'px"></i>' : '<i class="mote" style="' + st + f(r(2, 6)) + 'px"></i>';
    }
    return s;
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


  /* ---------- Arcane Library (id: galaxy) ---------- */
  var BK = ['#5b2a86', '#7a1f3d', '#1f4e5f', '#2d3a8c', '#8a5a1b', '#3b6b3a', '#6b2d5c', '#a8741f', '#243b6b', '#8c2f2f'];
  // Tall bookcase, viewBox 100 x 480, anchored bottom. Static art, drawn once.
  function bookshelf() {
    var rows = lite ? 5 : 7, rh = 480 / rows, out = '<rect width="100" height="480" fill="#1a0f08"/>', ro, x, y, w, h, c, lean;
    for (ro = 0; ro < rows; ro++) {
      y = (ro + 1) * rh - 7; x = 5 + r(0, 3);
      while (x < 90) {
        w = r(6, 11.5); h = r(rh * .48, rh - 16); c = BK[(R() * BK.length) | 0];
        if (x + w > 94) break;
        if (R() < .07) { x += r(8, 14); continue; }
        lean = R() < .08 ? r(8, 16) : 0;
        out += '<g' + (lean ? ' transform="rotate(' + f(lean) + ' ' + f(x + w) + ' ' + f(y) + ')"' : '') + '><rect x="' + f(x) + '" y="' + f(y - h) + '" width="' + f(w) + '" height="' + f(h) + '" rx="1" fill="' + c + '"/>' +
          (R() < .65 ? '<rect x="' + f(x) + '" y="' + f(y - h * r(.55, .8)) + '" width="' + f(w) + '" height="2" fill="#f5c46b" fill-opacity=".75"/>' : '') +
          '<rect x="' + f(x + 1) + '" y="' + f(y - h + 2) + '" width="1.3" height="' + f(h - 4) + '" fill="#fff" fill-opacity=".14"/></g>';
        x += w + (lean ? 6 : .6);
      }
      out += '<rect y="' + f(y) + '" width="100" height="7" fill="#2e1c0e"/><rect y="' + f(y) + '" width="100" height="1.4" fill="#f5c46b" fill-opacity=".35"/>';
    }
    out += '<rect width="4" height="480" fill="#24150a"/><rect x="96" width="4" height="480" fill="#24150a"/><rect width="100" height="5" fill="#33200f"/>';
    return '<svg viewBox="0 0 100 480" preserveAspectRatio="xMidYMax slice">' + out + '</svg>';
  }
  // Invented rune: a stem with one to three strokes (no font needed, so no tofu boxes on phones).
  function runeGlyph() {
    var d = 'M0 -6L0 6', n = 1 + ((R() * 3) | 0), i, y, dr;
    for (i = 0; i < n; i++) { y = r(-5, 3); dr = R() < .5 ? -1 : 1; d += 'M0 ' + f(y) + 'L' + f(dr * r(3, 5)) + ' ' + f(y + r(-3, 4)); }
    return d;
  }
  function runeRing() {
    var s = '<circle r="97" fill="none" stroke="#f5c46b" stroke-width="2.4"/><circle r="91" fill="none" stroke="#f5c46b" stroke-opacity=".7" stroke-width=".8"/>' +
      '<circle r="66" fill="none" stroke="#f5c46b" stroke-width="1.4"/><circle r="63" fill="none" stroke="#5eead4" stroke-opacity=".8" stroke-width=".8" stroke-dasharray="2 5"/>', i, n = 30;
    for (i = 0; i < n; i++) s += '<path transform="rotate(' + f(i * 360 / n) + ') translate(0 -78.5)" d="' + runeGlyph() + '" fill="none" stroke="#ffe7a8" stroke-width="1.7" stroke-linecap="round"/>';
    for (i = 0; i < 12; i++) s += '<line y1="-91" y2="-97" stroke="#f5c46b" stroke-width="1.6" transform="rotate(' + (i * 30) + ')"/>';
    return '<svg viewBox="-100 -100 200 200">' + s + '</svg>';
  }
  function runeStar() {
    var s = '', i, a, pts;
    [-90, 90].forEach(function (o, k) {
      pts = '';
      for (i = 0; i < 3; i++) { a = (o + i * 120) * Math.PI / 180; pts += f(58 * Math.cos(a)) + ',' + f(58 * Math.sin(a)) + ' '; }
      s += '<polygon points="' + pts + '" fill="' + (k ? '#5eead418' : '#f5c46b14') + '" stroke="' + (k ? '#5eead4' : '#f5c46b') + '" stroke-width="1.6" stroke-linejoin="round"/>';
    });
    for (i = 0; i < 6; i++) { a = (i * 60 + 30) * Math.PI / 180; s += '<circle cx="' + f(58 * Math.cos(a)) + '" cy="' + f(58 * Math.sin(a)) + '" r="3.2" fill="#ffe7a8"/>'; }
    s += '<circle r="29" fill="none" stroke="#f5c46b" stroke-width="1.4"/><circle r="15" fill="none" stroke="#5eead4" stroke-width="1"/><circle r="9" fill="#ffe7a8" fill-opacity=".85"/>';
    return '<svg viewBox="-100 -100 200 200">' + s + '</svg>';
  }
  function owl() {
    return '<svg viewBox="0 0 80 96"><defs><linearGradient id="owb" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8a5f3a"/><stop offset="1" stop-color="#4a2f1b"/></linearGradient>' +
      '<radialGradient id="owe"><stop offset="0" stop-color="#fff2b0"/><stop offset="1" stop-color="#f5a623"/></radialGradient></defs>' +
      '<g class="ow-body"><ellipse cx="40" cy="62" rx="26" ry="30" fill="url(#owb)"/><ellipse cx="40" cy="68" rx="15" ry="21" fill="#e7cfa3"/>' +
      '<path d="M33 58q7 5 14 0M32 66q8 5 16 0M33 74q7 5 14 0" fill="none" stroke="#b88d57" stroke-width="1.6" stroke-linecap="round"/>' +
      '<path d="M15 52Q8 74 22 90Q26 70 24 54Z" fill="#3a2414"/><path d="M65 52Q72 74 58 90Q54 70 56 54Z" fill="#3a2414"/>' +
      '<path d="M30 90h6v5h-6zM44 90h6v5h-6z" fill="#f59e0b"/></g>' +
      '<g class="ow-head"><path d="M16 34L20 11L33 24ZM64 34L60 11L47 24Z" fill="#5a3a22"/><ellipse cx="40" cy="36" rx="25" ry="22" fill="url(#owb)"/>' +
      '<circle cx="29" cy="35" r="11" fill="#f1dfb8"/><circle cx="51" cy="35" r="11" fill="#f1dfb8"/>' +
      '<circle cx="29" cy="35" r="7.5" fill="url(#owe)"/><circle cx="51" cy="35" r="7.5" fill="url(#owe)"/>' +
      '<circle cx="29" cy="35" r="3.4" fill="#1a0f05"/><circle cx="51" cy="35" r="3.4" fill="#1a0f05"/>' +
      '<circle cx="30.4" cy="33.6" r="1.1" fill="#fff"/><circle cx="52.4" cy="33.6" r="1.1" fill="#fff"/>' +
      '<ellipse class="ow-lid" cx="29" cy="35" rx="8.4" ry="8.4" fill="#5a3a22"/><ellipse class="ow-lid" cx="51" cy="35" rx="8.4" ry="8.4" fill="#5a3a22"/>' +
      '<path d="M37 40L43 40L40 48Z" fill="#f59e0b"/></g></svg>';
  }
  function arcaneScene() {
    var cs = [[12, 20, 26], [25, 11, 20], [79, 15, 24], [71, 33, 20], [89, 41, 26], [38, 58, 18], [61, 62, 22]],
        bs = [[8, 35, '#7a1f3d', '#b83a5e', -12, 8, 0, 7], [22, 53, '#1f4e5f', '#2fa3b8', 10, -10, 0, 9], [70, 26, '', '', -6, 6, 1, 8], [82, 50, '#5b2a86', '#9a5fe0', -8, 12, 0, 6.5]],
        out = '<i class="pm-warm"></i><i class="pm-arch"></i><i class="pm-beam"></i><i class="pm-circle"><b class="rc-glow"></b><b class="rc-spin">' + runeRing() + '</b><b class="rc-spin2">' + runeStar() + '</b></i>';
    bs.forEach(function (b) {
      var st = 'left:' + b[0] + '%;top:' + b[1] + '%;--bk:' + b[2] + ';--bk2:' + b[3] + ';--r0:' + b[4] + 'deg;--r1:' + b[5] + 'deg;--d:' + b[7] + 's;--dl:-' + f(r(0, 5)) + 's';
      out += b[6] ? '<i class="pm-book open" style="' + st + '"><u class="l"></u><u class="r"></u><u class="fl"></u></i>' : '<i class="pm-book" style="' + st + '"></i>';
    });
    cs.slice(0, lite ? 4 : 7).forEach(function (p) {
      out += '<i class="pm-candle" style="left:' + p[0] + '%;top:' + p[1] + '%;--h:' + p[2] + 'px;--d:' + f(r(5, 9)) + 's;--dl:-' + f(r(0, 6)) + 's;--fd:' + f(r(.35, .6)) + 's"></i>';
    });
    return '<div class="pm pm-arcane">' + out + '</div>';
  }

  /* ---------- Aurora extras ---------- */
  function constellation() {
    var P = [[6, 22], [30, 30], [54, 36], [72, 60], [108, 66], [106, 42]], c = '', i;
    for (i = 0; i < P.length; i++) c += '<circle cx="' + P[i][0] + '" cy="' + P[i][1] + '" r="' + (i % 2 ? 2 : 2.8) + '" fill="#e8fffa" style="--dl:-' + f(r(0, 4)) + 's"/>';
    return '<svg viewBox="0 0 120 80"><path pathLength="1" d="M6 22L30 30L54 36L72 60L108 66L106 42L54 36" fill="none" stroke="#b9fff0" stroke-opacity=".45" stroke-width=".9" stroke-linejoin="round"/>' + c + '</svg>';
  }
  function cabin() {
    return '<svg viewBox="0 0 120 80"><path d="M96 78L108 38L120 78Z M100 60L108 30L116 60Z" fill="#021014"/>' +
      '<rect x="10" y="38" width="64" height="34" fill="#05181d"/><polygon points="4,40 42,14 80,40" fill="#031014"/><polygon points="4,40 42,14 80,40 74,40 42,21 10,40" fill="#dff9f5" fill-opacity=".85"/>' +
      '<rect x="58" y="12" width="8" height="16" fill="#05181d"/><rect x="57" y="10" width="10" height="3" fill="#dff9f5" fill-opacity=".85"/>' +
      '<rect class="cb-win" x="19" y="48" width="14" height="12" fill="#ffcf6b"/><rect class="cb-win w2" x="51" y="48" width="14" height="12" fill="#ffb347"/><rect x="38" y="54" width="10" height="18" fill="#2a1507"/>' +
      '<ellipse cx="60" cy="76" rx="58" ry="5" fill="#cfeee8" fill-opacity=".55"/></svg>';
  }

  /* ---------- Sakura extras ---------- */
  function pagoda() {
    var s = '', i, y = 106, w, cx = 30;
    for (i = 0; i < 4; i++) {
      w = 26 - i * 4.5;
      s += '<rect x="' + f(cx - w * .55) + '" y="' + f(y - 14) + '" width="' + f(w * 1.1) + '" height="14"/><rect class="pg-w" x="' + f(cx - 2.2) + '" y="' + f(y - 10) + '" width="4.4" height="6" fill="#ffd48a"/>' +
        '<path d="M' + f(cx - w - 6) + ' ' + f(y - 12) + 'Q' + f(cx - w * .7) + ' ' + f(y - 13) + ' ' + f(cx - w * .5) + ' ' + f(y - 22) + 'L' + f(cx + w * .5) + ' ' + f(y - 22) + 'Q' + f(cx + w * .7) + ' ' + f(y - 13) + ' ' + f(cx + w + 6) + ' ' + f(y - 12) + 'Q' + f(cx) + ' ' + f(y - 17) + ' ' + f(cx - w - 6) + ' ' + f(y - 12) + 'Z"/>';
      y -= 21;
    }
    s += '<rect x="29.2" y="' + f(y - 6) + '" width="1.6" height="12"/><rect x="27" y="' + f(y - 2) + '" width="6" height="1.4"/><rect x="28" y="' + f(y - 5) + '" width="4" height="1.2"/>';
    return '<svg viewBox="0 0 60 110" fill="#2a0c1c">' + s + '</svg>';
  }
  function bridge() {
    var s = '<path d="M4 44Q65 -10 126 44L126 38Q65 -18 4 38Z"/><path d="M8 28Q65 -32 122 28" fill="none" stroke="#14050d" stroke-width="2"/><rect x="2" y="40" width="8" height="10"/><rect x="120" y="40" width="8" height="10"/>',
        i, t, x, yd, yr, ts = [.1, .25, .4, .55, .7, .85];
    for (i = 0; i < ts.length; i++) {
      t = ts[i]; x = (1 - t) * (1 - t) * 6 + 2 * t * (1 - t) * 65 + t * t * 124;
      yd = (1 - t) * (1 - t) * 38 + 2 * t * (1 - t) * -18 + t * t * 38; yr = (1 - t) * (1 - t) * 28 + 2 * t * (1 - t) * -32 + t * t * 28;
      s += '<line x1="' + f(x) + '" y1="' + f(yd + 1) + '" x2="' + f(x) + '" y2="' + f(yr) + '" stroke="#14050d" stroke-width="1.8"/>';
    }
    s += '<circle class="pg-w" cx="9" cy="26" r="3.2" fill="#ffb36b"/><circle class="pg-w" cx="121" cy="26" r="3.2" fill="#ffb36b"/>';
    return '<svg viewBox="0 0 130 50" fill="#14050d">' + s + '</svg>';
  }
  function toro() {
    return '<svg viewBox="0 0 30 50" fill="#14050d"><polygon points="2,12 15,2 28,12"/><rect x="8" y="12" width="14" height="12"/><rect class="pg-w" x="11" y="14" width="8" height="8" fill="#ffcf8a"/>' +
      '<rect x="13" y="24" width="4" height="6"/><polygon points="6,30 24,30 22,34 8,34"/><rect x="12" y="34" width="6" height="10"/><rect x="6" y="44" width="18" height="4"/></svg>';
  }


  /* ---------- Sakura cinema ---------- */
  // A blossoming cherry tree: tapered boughs plus clusters of blossoms. Static SVG, drawn once.
  function blossomTree(depth, big) {
    var wood = '', tips = [], tone = ['', '', '', '', ''], halo = '', i, k, tp, an, dd;
    function limb(x, y, a, len, w, d) {
      var x2 = x + Math.cos(a) * len, y2 = y + Math.sin(a) * len, b = a + r(-.28, .28), n, sp, j;
      wood += '<path d="M' + f(x) + ' ' + f(y) + 'Q' + f(x + Math.cos(b) * len * .55) + ' ' + f(y + Math.sin(b) * len * .55) + ' ' + f(x2) + ' ' + f(y2) + '" stroke-width="' + f(Math.max(w, .8)) + '"/>';
      if (d <= 0 || len < 12) { tips.push([x2, y2]); return; }
      n = (d > 2 || R() < .45) ? 2 : 3; sp = r(.5, .85);
      for (j = 0; j < n; j++) limb(x2, y2, a + (j - (n - 1) / 2) * sp + r(-.18, .18) - .04, len * r(.7, .82), w * .66, d - 1);
      if (d <= 3 && R() < .6) tips.push([x2, y2]);
    }
    function disc(c, rad) {
      return 'M' + f(c[0] - rad) + ' ' + f(c[1]) + 'a' + f(rad) + ' ' + f(rad) + ' 0 1 0 ' + f(rad * 2) + ' 0a' + f(rad) + ' ' + f(rad) + ' 0 1 0 ' + f(-rad * 2) + ' 0Z';
    }
    limb(60, 560, -1.38, big ? 170 : 150, big ? 20 : 15, depth);
    for (i = 0; i < tips.length; i++) {
      tp = tips[i];
      halo += disc([tp[0] + r(-4, 4), tp[1] + r(-4, 4)], r(15, 24));
      for (k = 0; k < (big ? 7 : 5); k++) {
        an = R() * 6.283; dd = R() * 15;
        tone[(R() * 5) | 0] += disc([tp[0] + Math.cos(an) * dd, tp[1] + Math.sin(an) * dd], r(4, 9.5));
      }
    }
    return '<svg viewBox="0 0 420 560" preserveAspectRatio="xMinYMax meet"><g fill="none" stroke="#1a0711" stroke-linecap="round">' + wood + '</g>' +
      '<path d="' + halo + '" fill="#ff9ec4" fill-opacity=".16"/>' +
      ['#f77fae', '#ff9ec4', '#ffb7d5', '#ffd0e2', '#fff0f6'].map(function (c, n) {
        return '<path d="' + tone[n] + '" fill="' + c + '" fill-opacity="' + (n < 3 ? '.88' : '.95') + '"/>';
      }).join('') + '</svg>';
  }
  // Soft hazy ridge line (far hills); fades into the ground colour at the bottom.
  function ridge(id, c0, c1, base, amp, n) {
    var pts = [], i, d, mx;
    for (i = 0; i <= n; i++) pts.push([i * 1000 / n, base + r(-amp, amp)]);
    d = 'M0 200L0 ' + f(pts[0][1]);
    for (i = 1; i <= n; i++) {
      mx = (pts[i - 1][0] + pts[i][0]) / 2;
      d += 'Q' + f(pts[i - 1][0]) + ' ' + f(pts[i - 1][1]) + ' ' + f(mx) + ' ' + f((pts[i - 1][1] + pts[i][1]) / 2);
    }
    d += 'L1000 ' + f(pts[n][1]) + 'L1000 200Z';
    return '<svg viewBox="0 0 1000 200" preserveAspectRatio="none"><defs><linearGradient id="' + id + '" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="' + c0 +
      '"/><stop offset="1" stop-color="' + c1 + '"/></linearGradient></defs><path d="' + d + '" fill="url(#' + id + ')"/></svg>';
  }
  // A rope of festival lanterns sagging across the sky.
  function festoon() {
    var s = '', i, n = lite ? 5 : 8, t, x, y, cols = ['#ffd27a', '#ff8a5c', '#ffb7d5'];
    for (i = 0; i < n; i++) {
      t = (i + .7) / (n + .4);
      x = (1 - t) * (1 - t) * -2 + 2 * t * (1 - t) * 50 + t * t * 102;
      y = (1 - t) * (1 - t) * 10 + 2 * t * (1 - t) * 66 + t * t * 6;
      s += '<b style="left:' + f(x) + '%;top:' + f(y) + '%;--c:' + cols[i % 3] + ';--dl:-' + f(i * .55) + 's"></b>';
    }
    return '<svg viewBox="0 0 100 100" preserveAspectRatio="none"><path d="M-2 10Q50 66 102 6" fill="none" stroke="#ffd0e2" stroke-opacity=".5" stroke-width="1.2" vector-effect="non-scaling-stroke"/></svg>' + s;
  }
  function fireflies() {
    var s = '', i, n = lite ? 5 : 11;
    for (i = 0; i < n; i++) s += '<b style="left:' + f(r(4, 94)) + '%;top:' + f(r(46, 92)) + '%;--d:' + f(r(5, 9)) + 's;--dl:-' + f(r(0, 9)) + 's;--dx:' + f(r(-26, 26)) + 'px;--dy:' + f(r(-34, -8)) + 'px"></b>';
    return s;
  }
  function swirl() {
    var s = '', i;
    if (lite) return s;
    for (i = 0; i < 14; i++) s += '<b style="--o:' + f(r(-26, 26)) + 'px;--s:' + f(r(8, 14)) + 'px;--dl:' + f(3 + i * .13 + r(0, .25)) + 's"></b>';
    return s;
  }
  function bokeh() {
    var s = '', i, n = 7, tint = ['#ffd0e2', '#ffb7d5', '#ffe3a8'];
    for (i = 0; i < n; i++) s += '<b style="--x:' + f(r(2, 92)) + '%;--y:' + f(r(6, 88)) + '%;--s:' + f(r(46, 120)) + 'px;--o:' + f(r(.25, .55)) + ';--t:' + tint[i % 3] + ';--d:' + f(r(14, 26)) + 's;--dl:-' + f(r(0, 14)) + 's;--dx:' + f(r(-30, 30)) + 'px;--dy:' + f(r(-34, 20)) + 'px"></b>';
    return s;
  }

  /* ---------- Matrix extras ---------- */
  function codeCols(n, step, off, fs0, dMin, dMax, rows) {
    var G = '01アイウエオカキクケコサシスセソ', cols = '', i, k, tail;
    for (i = 0; i < n; i++) {
      tail = '';
      for (k = 0; k < rows; k++) tail += G.charAt((R() * G.length) | 0) + '<br>';
      cols += '<i style="--x:' + f(off + i * step) + '%;--d:' + f(r(dMin, dMax)) + 's;--dl:-' + f(r(0, dMax)) + 's;--fs:' + (fs0 + (i % 3) * 2) + 'px"><u>' + tail + '</u></i>';
    }
    return cols;
  }

  function premiumScene(t) {
    var html = '', i, s;
    if (t === 'aurora') {
      // moon + reflection, three mountain ridges, a pine line, shooting star, twinkling stars, snow
      s = '';
      for (i = 0; i < 26; i++) s += '<b style="left:' + f(r(2, 98)) + '%;top:' + f(r(2, 46)) + '%;--s:' + f(r(1, 2.6)) + 'px;--d:' + f(r(2.5, 6)) + 's;--dl:-' + f(r(0, 6)) + 's"></b>';
      html = '<div class="pm pm-aurora"><span class="pm-stars">' + s + '</span><i class="pm-curtain"></i><i class="pm-const">' + constellation() + '</i><i class="pm-moon"></i><i class="pm-halo"></i><i class="pm-shoot"></i><i class="pm-shoot s2"></i>' +
        '<i class="pm-ridge r3"></i><i class="pm-ridge r2"></i><i class="pm-ridge"></i><i class="pm-cabin">' + cabin() + '<u style="--dl:0s"></u><u style="--dl:-1.7s"></u><u style="--dl:-3.4s"></u></i>' +
        '<i class="pm-lake"></i><i class="pm-dust"></i><i class="pm-snow"></i><i class="pm-snow s2"></i></div>';
    } else if (t === 'lava') {
      html = '<div class="pm pm-crystal"><i class="pm-ceil"></i><i class="pm-pulse"></i><i class="pm-pulse p2"></i><i class="pm-orbit"><b></b><b></b><b></b></i>' +
        '<i class="pm-hero"><u class="hg"></u><u class="hl"></u><u class="hr"></u></i></div>';
    } else if (t === 'galaxy') {
      return ['pm', arcaneScene()];
    } else if (t === 'sakura') {
      var birds = '', sky = '';
      for (i = 0; i < (lite ? 2 : 4); i++) birds += '<b style="--y:' + f(r(8, 30)) + '%;--s:' + f(r(12, 20)) + 'px;--d:' + f(r(34, 52)) + 's;--dl:-' + f(r(0, 40)) + 's"></b>';
      for (i = 0; i < (lite ? 4 : 8); i++) sky += '<b style="--x:' + f(r(4, 94)) + '%;--s:' + f(r(9, 15)) + 'px;--d:' + f(r(34, 56)) + 's;--dl:-' + f(r(0, 50)) + 's;--dx:' + f(r(-60, 60)) + 'px"></b>';
      html = '<div class="pm pm-sakura"><i class="pm-moon"></i><i class="pm-mring"></i><i class="pm-streak"></i><i class="pm-rays"></i><i class="pm-shoot"></i>' +
        '<i class="pm-cloud"></i><i class="pm-cloud c2"></i><span class="pm-flock">' + birds + '</span>' +
        '<i class="pm-rdg">' + ridge('skg1', '#a0436d', '#4a1633', 70, 26, 7) + '</i><i class="pm-rdg rn">' + ridge('skg2', '#6a2447', '#2a0c1c', 78, 22, 9) + '</i>' +
        '<i class="pm-fuji"></i><i class="pm-mist"></i><i class="pm-pagoda">' + pagoda() + '</i><i class="pm-mist m2"></i><i class="pm-torii"></i>' +
        '<i class="pm-toro">' + toro() + '</i><i class="pm-bridge">' + bridge() + '</i>' +
        '<i class="pm-pond"></i><i class="pm-mref"></i><i class="pm-glint"></i><i class="pm-wpet"></i>' +
        '<i class="pm-fest">' + festoon() + '</i>' +
        '<i class="pm-lantern l1"></i><i class="pm-lantern l2"></i><i class="pm-lantern l3"></i><span class="pm-skyl">' + sky + '</span>' +
        '<i class="pm-koi"></i><i class="pm-koi k2"></i><i class="pm-ripple"></i><i class="pm-ripple r2"></i>' +
        '<span class="pm-swirl">' + swirl() + '</span><span class="pm-ffl">' + fireflies() + '</span><i class="pm-gust"></i></div>';
    } else if (t === 'matrix') {
      var faces = '', term;
      for (i = 1; i <= 6; i++) faces += '<u class="c' + i + '"></u>';
      term = '<u style="--w:15ch;--n:15;--dl:0s">&gt; link.establish</u><u style="--w:18ch;--n:18;--dl:.9s">&gt; decrypt 0x7F3A9C</u><u style="--w:17ch;--n:17;--dl:1.8s">&gt; signal 98% [OK]</u><s></s>';
      html = '<div class="pm pm-matrix">' + (lite ? '' : '<span class="pm-code bk">' + codeCols(18, 5.4, 1.5, 8, 9, 15, 9) + '</span>') + '<span class="pm-code">' + codeCols(lite ? 9 : 14, 7, 3, 11, 5, 10, 7) + '</span>' +
        '<i class="pm-grid"></i><i class="pm-ret"></i><i class="pm-radar"></i><i class="pm-cube">' + faces + '</i><i class="pm-term">' + term + '</i>' +
        '<i class="pm-scan"></i><i class="pm-hud h1"></i><i class="pm-hud h2"></i><i class="pm-hud h3"></i><i class="pm-glitch"></i></div>';
    } else if (t === 'storm') {
      html = '<div class="pm pm-cw"><i class="pm-pend"></i><i class="pm-pend p2"></i>' + steam() + '<i class="pm-pipe"></i><i class="pm-gauge"></i></div>';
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
        ['a', '<div class="a"></div>'],
        crystals('d', 15, 70, 150, 4),
        ['f', '<div class="f"></div>'],
        crystals('e', 11, 90, 210, 9),
        ['h', '<div class="h"></div>'],
        premiumScene('lava')
      ];
      case 'galaxy': return [
        ['sl', '<div class="ar-sh ar-l lx" style="--k:3">' + bookshelf() + '</div>'],
        ['sr', '<div class="ar-sh ar-r lx" style="--k:3">' + bookshelf() + '<i class="ow">' + owl() + '</i></div>'],
        premiumScene('galaxy')
      ];
      case 'sakura': return [
        pines('d', 8, 85, 180, '#2a0c1c', 30, 4),
        ['e', '<div class="e"></div>'],
        ['f', '<div class="f"></div>'],
        premiumScene('sakura'),
        ['sk2', lite ? '' : '<div class="sk-tree sk-tree2 lx" style="--k:4">' + blossomTree(5, false) + '</div>'],
        ['sk1', '<div class="sk-tree lx" style="--k:7">' + blossomTree(6, true) + '</div>'],
        ['skb', lite ? '' : '<div class="sk-bokeh lx" style="--k:14">' + bokeh() + '</div>']
      ];
      case 'matrix': return [
        ['d', '<div class="d"></div>'],
        ['f', '<div class="f"></div>'],
        premiumScene('matrix')
      ];
      case 'storm': return [
        ['f', '<div class="f"></div>'],
        gearCluster('g', 'tl', [30, 40, 150, 22], [[95, 14, 50]], true, 3),
        gearCluster('g', 'br', [-30, -30, 150, 22], [[100, 15, -150]], true, 3),
        ['clk', clockFace()],
        gearCluster('d', 'bl', [60, -80, 115, 16], [[72, 10, -52], [96, 14, -8], [50, 8, -78]], false, 8),
        gearCluster('e', 'tr', [-40, 70, 125, 20], [[78, 12, 150], [54, 8, 95], [88, 13, 175]], false, 8),
        ['h', '<div class="h"></div>'],
        premiumScene('storm')
      ];
    }
    return [];
  }

  /* ---------- scene builder (wraps the game's own) ---------- */
  // The scene's layers are generated and parsed into a fragment *while the wipe
  // is still sweeping up* (prewarm), so the swap itself is a single cheap insert.
  var pre = null;
  function frag(t) {
    var html = '', tp = document.createElement('template');
    layers(t).forEach(function (l) { html += l[1]; });
    tp.innerHTML = html;
    return tp.content;
  }
  function prewarm(t) {
    pre = null;
    setTimeout(function () { try { pre = { t: t, f: frag(t) }; } catch (e) { pre = null; } }, 60);
  }
  function build(t, soft) {
    if (typeof origBuild === 'function') origBuild(t);
    var el = document.getElementById('thx');
    if (!el) return;
    var p = el.querySelector('.p');
    var fr = (pre && pre.t === t) ? pre.f : frag(t);
    pre = null;
    el.insertBefore(fr, p || null);
    if ((t === 'lava' || t === 'storm' || t === 'galaxy') && p) p.innerHTML = particles(t);
    if (soft) {
      // Circle reveal is already the entrance. Replaying the fade-in under it was the "blink".
      el.classList.remove('pre'); el.classList.remove('enter');
      return;
    }
    // restart the entrance on the next frame instead of forcing a synchronous reflow
    el.classList.remove('enter'); el.classList.add('pre');
    requestAnimationFrame(function () { el.classList.remove('pre'); el.classList.add('enter'); });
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
    if (t === 'lava') {                                // faceted crystal teeth
      d = 'M0 ' + H + ' V110'; for (x = 0; x < W; x += 90) d += ' L' + (x + 30) + ' ' + ((r(20, 60)) | 0) + ' L' + (x + 60) + ' 100 L' + (x + 90) + ' 110';
      return d + ' V' + H + ' H0Z';
    }
    if (t === 'galaxy') {                              // gothic library arches
      d = 'M0 ' + H + ' V110'; for (x = 0; x < W; x += 100) d += ' Q' + (x + 8) + ' 70 ' + (x + 50) + ' 22 Q' + (x + 92) + ' 70 ' + (x + 100) + ' 110';
      return d + ' V' + H + ' H0Z';
    }
    if (t === 'sakura') {                              // scalloped petals
      d = 'M0 ' + H + ' V100'; for (x = 0; x < W; x += 80) d += ' Q' + (x + 20) + ' 40 ' + (x + 40) + ' 70 Q' + (x + 60) + ' 40 ' + (x + 80) + ' 100';
      return d + ' V' + H + ' H0Z';
    }
    if (t === 'storm') {                               // gear teeth
      d = 'M0 ' + H + ' V90'; for (x = 0; x < W; x += 50) d += ' V50 H' + (x + 28) + ' V90 H' + (x + 50);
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
  var wipeTimer = 0, xuiTimer = 0;
  function wipe(t, swap) {
    var w = ensureWipe();
    clearTimeout(wipeTimer);
    w.classList.remove('go'); void w.offsetWidth;
    w.setAttribute('data-w', t);
    w.innerHTML = edge(t, 't') + '<div class="bd"></div>' + edge(t, 'b');
    w.classList.add('go');
    prewarm(t);
    doc.classList.add('xui'); clearTimeout(xuiTimer);
    xuiTimer = setTimeout(function () { doc.classList.remove('xui'); }, 1700);
    wipeTimer = setTimeout(swap, 750);               // screen is fully covered here
    w.onanimationend = function () { w.classList.remove('go'); w.innerHTML = ''; };
  }

  /* ---------- applyTheme (replaces the game's fade-swap) ---------- */
  var previewId = null;                                  // theme being previewed (not owned yet)

  /* ---------- reveal: the whole page cross-fades on the GPU ----------
     The old wipe only covered the background, so the UI (cards, buttons, text)
     changed colour instantly = a visible blink. With the View Transitions API
     the browser snapshots the old page, applies the new theme underneath, and
     reveals it with a circle growing from where the player tapped. Nothing is
     repainted per frame, so it stays smooth. Browsers without it keep the wipe. */
  var lastPt = null, curVT = null, vtTimer = 0, pendingT = null;
  addEventListener('pointerdown', function (e) { lastPt = { x: e.clientX, y: e.clientY, t: Date.now() }; }, { passive: true, capture: true });
  function reveal(t) {
    if (typeof document.startViewTransition !== 'function') return false;
    var W = innerWidth, H = innerHeight;
    var p = (lastPt && Date.now() - lastPt.t < 4000) ? lastPt : { x: W / 2, y: H * .4 };
    var rad = Math.ceil(Math.hypot(Math.max(p.x, W - p.x), Math.max(p.y, H - p.y)));
    if (curVT) { try { curVT.skipTransition(); } catch (e) {} }
    doc.style.setProperty('--vx', p.x + 'px'); doc.style.setProperty('--vy', p.y + 'px');
    doc.classList.add('thx-vt');
    var vt;
    // Generate the whole scene now (before the old page is snapshotted) so the
    // transition callback is only a cheap DOM swap and never freezes a frame.
    try { pre = { t: t, f: frag(t) }; } catch (e) { pre = null; }
    try {
      vt = document.startViewTransition(function () { pendingT = null; body.dataset.t = t; build(t, true); watchFps(); });
    } catch (e) { doc.classList.remove('thx-vt'); return false; }
    pendingT = t;
    curVT = vt;
    function done() { if (curVT === vt) { curVT = null; pendingT = null; doc.classList.remove('thx-vt'); } clearTimeout(vtTimer); }
    clearTimeout(vtTimer); vtTimer = setTimeout(function () { if (curVT === vt) done(); }, 2200);
    vt.ready.then(function () {
      doc.animate(
        { clipPath: ['circle(0px at ' + p.x + 'px ' + p.y + 'px)', 'circle(' + rad + 'px at ' + p.x + 'px ' + p.y + 'px)'] },
        { duration: 720, easing: 'cubic-bezier(.4,0,.15,1)', fill: 'forwards', pseudoElement: '::view-transition-new(root)' }
      );
    }).catch(function () {});
    vt.finished.then(done, done);
    return true;
  }
  /* Light path for phones: fade the scene out (opacity only, runs on the GPU), build the
     next scene while it is invisible, then fade it in. No page snapshot, no clip-path. */
  var dipT = 0, prebT = 0;
  function canReveal() {
    var fine = window.matchMedia && matchMedia('(pointer:fine)').matches;
    return fine && !lite && !doc.classList.contains('thx-eco');
  }
  function dip(t) {
    pendingT = t;
    clearTimeout(dipT); clearTimeout(prebT);
    body.classList.add('thx-swap');
    pre = null;
    prebT = setTimeout(function () { try { pre = { t: t, f: frag(t) }; } catch (e) { pre = null; } }, 60);  // heavy work happens while it fades
    dipT = setTimeout(function () {
      pendingT = null; body.dataset.t = t; build(t); watchFps();
      requestAnimationFrame(function () { body.classList.remove('thx-swap'); });
    }, 300);
    return true;
  }
  /* Smooth theme change: one full-screen veil in the new theme's colours. It fades in
     (opacity only, runs on the GPU), the page changes while it is fully opaque (so no
     half-recoloured UI is ever visible), then it fades out. Each step waits for the
     previous animation to really finish, so a slow phone just takes a moment longer
     instead of glitching. */
  var veilTok = 0, veilAnims = [];
  function veilStop() {
    var v = document.getElementById('thxv');
    veilAnims.forEach(function (a) { try { a.cancel(); } catch (e) {} }); veilAnims = [];
    if (v) v.style.visibility = 'hidden';
    doc.classList.remove('thx-vt');
  }
  function veil(t) {
    if (!body.animate) return false;
    var v = document.getElementById('thxv');
    if (!v) {
      v = document.createElement('div'); v.id = 'thxv'; v.setAttribute('aria-hidden', 'true');
      v.style.cssText = 'position:fixed;left:0;right:0;top:0;z-index:58;pointer-events:none;visibility:hidden;will-change:transform;contain:strict;--e:150px;height:calc(100vh + 300px);transform:translate3d(0,calc(100vh + 20px),0)';
      body.appendChild(v);
    }
    // themed curtain: its leading edge is the theme's own shape (waves, flames, pines, skyline...)
    v.setAttribute('data-w', t);
    v.innerHTML = edge(t, 't') + '<div class="bd"></div>' + edge(t, 'b');
    var tok = ++veilTok;
    veilAnims.forEach(function (a) { try { a.cancel(); } catch (e) {} }); veilAnims = [];
    pendingT = t; pre = null;
    v.style.visibility = 'visible';
    var a = v.animate([{ transform: 'translate3d(0,calc(100vh + 20px),0)' }, { transform: 'translate3d(0,-150px,0)' }], { duration: 560, easing: 'cubic-bezier(.65,0,.35,1)', fill: 'forwards' });
    veilAnims = [a];
    clearTimeout(prebT);
    prebT = setTimeout(function () {                      // build the next scene while the veil fades in
      if (tok === veilTok) { try { pre = { t: t, f: frag(t) }; } catch (e) { pre = null; } }
    }, 40);
    a.finished.then(function () {
      if (tok !== veilTok) return;
      doc.classList.add('thx-vt');                        // no colour transitions while covered
      pendingT = null; body.dataset.t = t; build(t); watchFps();   // scene's own fade-in plays as the curtain lifts
      requestAnimationFrame(function () { requestAnimationFrame(function () {
        if (tok !== veilTok) return;
        var b = v.animate([{ transform: 'translate3d(0,-150px,0)' }, { transform: 'translate3d(0,calc(-100% - 20px),0)' }], { duration: 680, easing: 'cubic-bezier(.5,0,.3,1)', fill: 'forwards' });
        veilAnims.push(b);
        b.finished.then(function () { if (tok === veilTok) veilStop(); }, function () {});
      }); });
    }, function () {});
    return true;
  }
  function go(t) {
    var thx = document.getElementById('thx'), w = document.getElementById('thxw');
    if (pendingT === t) return;                           // already switching to it (e.g. tab change mid-reveal)
    clearTimeout(wipeTimer); clearTimeout(dipT); clearTimeout(prebT);   // a newer request cancels a pending swap
    pendingT = null;
    if (body.dataset.t === t && thx && thx.firstChild) { veilTok++; veilStop(); body.classList.remove('thx-swap'); if (w) w.classList.remove('go'); return; }
    if (!body.dataset.t || calm()) { body.dataset.t = t; build(t); watchFps(); return; }
    if (veil(t)) return;
    if (dip(t)) return;
    pendingT = t;
    wipe(t, function () {
      // Swap on a frame boundary so DOM work never lands mid-paint, with a
      // timeout fallback for throttled/background tabs where rAF can stall.
      var done = false;
      function swap() { if (done) return; done = true; pendingT = null; body.dataset.t = t; build(t); watchFps(); }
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
  var scrolling = false, scrollT = 0, lastO = 0, smilOff = false;
  function loop() {
    if (scrolling) { raf = 0; return; }                  // restyling the whole scene mid-scroll = jank
    cx += (tx - cx) * .06; cy += (ty - cy) * .06;
    var el = document.getElementById('thx');
    if (el) { el.style.setProperty('--px', cx.toFixed(3)); el.style.setProperty('--py', cy.toFixed(3)); }
    raf = (Math.abs(tx - cx) + Math.abs(ty - cy) > .002) ? requestAnimationFrame(loop) : 0;
  }
  function kick() { if (!raf && !scrolling) raf = requestAnimationFrame(loop); }
  if (!lite) {
    addEventListener('pointermove', function (e) {
      if (e.pointerType === 'touch') return;
      tx = (e.clientX / innerWidth - .5) * 2; ty = (e.clientY / innerHeight - .5) * 2; kick();
    }, { passive: true });
    addEventListener('deviceorientation', function (e) {
      if (e.gamma == null || scrolling) return;
      var n = performance.now(); if (n - lastO < 40) return; lastO = n;   // sensors fire at 60Hz+
      var nx = Math.max(-1, Math.min(1, e.gamma / 30)), ny = Math.max(-1, Math.min(1, (e.beta - 45) / 40));
      if (Math.abs(nx - tx) < .04 && Math.abs(ny - ty) < .04) return;     // ignore sensor noise
      tx = nx; ty = ny; kick();
    }, { passive: true });
  }

  /* ---------- keep scrolling smooth ----------
     While the page (or any inner list) scrolls, freeze the two things that cost
     main-thread time: the parallax restyle and the SMIL aurora morph. Both
     resume 160ms after the last scroll event. */
  function smil(pause) {
    var a = document.querySelectorAll('#thx svg'), i;
    for (i = 0; i < a.length; i++) {
      if (!a[i].pauseAnimations || !a[i].querySelector('animate')) continue;
      try { pause ? a[i].pauseAnimations() : a[i].unpauseAnimations(); } catch (e) {}
    }
  }
  addEventListener('scroll', function () {
    if (!scrolling) { scrolling = true; doc.classList.add('thx-scroll'); if (!smilOff) smil(true); }
    clearTimeout(scrollT);
    scrollT = setTimeout(function () { scrolling = false; doc.classList.remove('thx-scroll'); if (!smilOff) smil(false); kick(); }, 160);
  }, { passive: true, capture: true });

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
        smilOff = true;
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
    aurora: ['Aurora', 'Light curtains, a constellation, a snowed-in cabin with chimney smoke, a mirror lake and shooting stars.'],
    lava:   ['Crystal', 'Glowing crystal caves, a spinning gem, light shafts and drifting shards.'],
    galaxy: ['Arcane', "A wizard's library: floating books and candles, a glowing rune circle, a moonlit window and a watchful owl."],
    sakura: ['Sakura', 'A blossoming cherry tree over a moonlit pond: Fuji, pagoda, torii and moon bridge, festival lanterns, cranes, koi, fireflies and petal storms.'],
    matrix: ['Matrix', 'Layered code rain, a radar sweep, a spinning wireframe cube, a live terminal and glitch pulses.'],
    storm:  ['Clockwork', 'Meshing brass gears, a giant clock, swinging pendulums and drifting steam.']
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

    var vtp = curVT;                                       // reveal started by the apply() above, if any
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
    // Adding the panel while the page is being snapshotted made it pop in half-way
    // through the reveal. Slide it up once the reveal has finished instead.
    var sh0 = sheet, shown = false;
    function showSheet() {
      if (shown) return; shown = true;
      if (sheet !== sh0) return;
      document.body.appendChild(sh0);
      void sh0.offsetWidth; sh0.classList.add('on');
      var c = sh0.querySelector('.thb-cancel'); if (c) c.focus({ preventScroll: true });
    }
    if (vtp) { vtp.finished.then(showSheet, showSheet); setTimeout(showSheet, 1100); } else showSheet();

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
      // The cloud bridge may finish wrapping setTh after this file loads, so
      // capture the original function above and mirror the purchase here.
      var canRecord = !!(window.RVCloud && typeof RVCloud.recordPurchase === 'function');
      if (canRecord) window.__rvThemePurchase = true;
      try { origSetTh(id); ok = owned(id); } catch (e) {}
      finally { if (canRecord) window.__rvThemePurchase = false; }
      if (ok && canRecord) {
        try { RVCloud.recordPurchase('theme', id); } catch (e) {}
      }
      if (ok) {
        closePreview(false);                               // already showing the new theme, nothing to revert
        try { burst(innerWidth / 2, innerHeight * .55, 40); } catch (e) {}
      } else { buy.disabled = false; closePreview(true); }
    };
    document.addEventListener('keydown', onKey, true);
  }

  // Owned themes switch straight away; locked ones go through preview + confirm.
  window.setTh = function (id) {
    if (owned(id)) { closePreview(false); return origSetTh(id); }
    openPreview(id);
  };

  /* ---------- the page may already have a theme running: upgrade it in place ---------- */
  if (body.dataset.t && document.getElementById('thx')) build(body.dataset.t);
})();
