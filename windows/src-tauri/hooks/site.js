// SoundQuar W0: checks inside the soundcloud.com page (injected at document start).
// Everything it sends to the app is numbers, yes/no answers and class names of the site's own markup:
// never titles, names, addresses, tokens or other page text.
(function () {
  if (window.__sqSpike) return;

  function post(payload) {
    try {
      window.__TAURI_INTERNALS__.invoke('sq_post', { payload: payload });
      return true;
    } catch (e) { return false; }
  }
  function q(s) { return document.querySelector(s); }
  function secs(el) {
    var m = el && (el.textContent || '').match(/\d+(?::\d+)+/);
    return m ? m[0].split(':').reduce(function (a, p) { return a * 60 + parseInt(p, 10); }, 0) : -1;
  }
  function classes(el, allowed) {   // only the listed state classes, if present
    if (!el) return [];
    return allowed.filter(function (c) { return el.classList.contains(c); });
  }
  function player() {
    var p = q('.playControls__play'), t = q('.playbackSoundBadge__titleLink');
    return {
      controls: !!q('.playControls'),
      playButton: !!p,
      state: classes(p, ['playing', 'disabled']),
      hasTrack: !!t,
      position: secs(q('.playbackTimeline__timePassed')),
      duration: secs(q('.playbackTimeline__duration')),
      shuffleButton: !!q('.playControls .shuffleControl')
    };
  }
  function audio() {
    return Array.prototype.slice.call(document.querySelectorAll('audio, video')).slice(0, 4).map(function (a) {
      return { paused: a.paused, time: Math.round(a.currentTime * 10) / 10, ready: a.readyState, muted: a.muted,
               volume: Math.round(a.volume * 100) / 100 };
    });
  }
  // Audio elements the site creates without adding them to the page are seen through play().
  var made = [];
  var origPlay = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function () {
    if (made.indexOf(this) < 0 && made.length < 8) made.push(this);
    return origPlay.apply(this, arguments);
  };
  function allAudio() {
    var list = audio();
    made.forEach(function (a) {
      if (!a.isConnected) list.push({ detached: true, paused: a.paused, time: Math.round(a.currentTime * 10) / 10,
                                      ready: a.readyState, muted: a.muted, volume: Math.round(a.volume * 100) / 100 });
    });
    return list;
  }
  // ---- Looking into embedded parts of the page (copied from the Mac bridge.js) -----------------
  var FRAME_OFF = typeof WeakMap === 'function' ? new WeakMap() : null;
  function roots() {
    var out = [{ root: document, ox: 0, oy: 0 }];
    for (var i = 0; i < out.length && out.length < 200; i++) {
      var cur = out[i], all = cur.root.querySelectorAll('*');
      for (var j = 0; j < all.length; j++) {
        var el = all[j];
        if (el.shadowRoot) out.push({ root: el.shadowRoot, ox: cur.ox, oy: cur.oy });
        if (el.tagName === 'IFRAME' || el.tagName === 'FRAME') {
          var d = null;
          try { d = el.contentDocument; } catch (e) {}
          if (d && d.documentElement) {
            var r = el.getBoundingClientRect();
            out.push({ root: d, ox: cur.ox + r.left + (el.clientLeft || 0), oy: cur.oy + r.top + (el.clientTop || 0), frame: true });
          }
        }
      }
    }
    return out;
  }
  function deepAll(sel) {
    var res = [], rs = roots();
    for (var i = 0; i < rs.length; i++) {
      var found = rs[i].root.querySelectorAll(sel);
      for (var j = 0; j < found.length; j++) {
        res.push(found[j]);
        if (FRAME_OFF && (rs[i].ox || rs[i].oy)) FRAME_OFF.set(found[j], [rs[i].ox, rs[i].oy]);
      }
    }
    return res;
  }
  function rectOf(el) {
    var r = el.getBoundingClientRect(), o = (FRAME_OFF && FRAME_OFF.get(el)) || [0, 0];
    return { left: r.left + o[0], top: r.top + o[1], width: r.width, height: r.height, bottom: r.bottom + o[1] };
  }
  function clsStr(el) { return String(el.className && el.className.baseVal !== undefined ? el.className.baseVal : el.className); }
  function cls(el) { return el.tagName.toLowerCase() + '.' + clsStr(el).trim().split(/\s+/).slice(0, 3).join('.'); }
  function labelOf(el) { return (el.getAttribute('title') || el.getAttribute('aria-label') || '').trim(); }
  function unusable(el, lab) {
    return /unavailable|disabled/i.test(lab) || /disabled/i.test(clsStr(el)) || el.getAttribute('aria-disabled') === 'true' || el.disabled;
  }
  function playCandidates() {
    var seen = [], out = [];
    var list = deepAll('.sc-button-play, a.playButton, button.playButton, [title], [aria-label]');
    for (var i = 0; i < list.length; i++) {
      var el = list[i];
      if (el.closest('.playControls') || seen.indexOf(el) >= 0) continue;
      var isClassBtn = el.matches('.sc-button-play, a.playButton, button.playButton');
      var lab = labelOf(el);
      if (!isClassBtn && !/^(play|pause)\b/i.test(lab)) continue;
      if (unusable(el, lab)) continue;
      var r = rectOf(el);
      if (r.width <= 0 || r.height <= 0) continue;
      seen.push(el);
      out.push({ el: el, w: r.width, h: r.height, cx: r.left + r.width / 2, cy: r.top + r.height / 2 });
    }
    return out;
  }
  function iconButtons() {
    var out = [], seen = [];
    var list = deepAll('button, a, [role="button"]');
    for (var i = 0; i < list.length; i++) {
      var el = list[i];
      if (el.closest('.playControls')) continue;
      var r = rectOf(el);
      if (r.width < 40 || r.width > 170 || r.height < 40) continue;
      var ratio = r.width / r.height;
      if (ratio < 0.85 || ratio > 1.18 || !el.querySelector('svg') || el.querySelector('img')) continue;
      if (unusable(el, labelOf(el))) continue;
      if (seen.some(function (s) { return s.contains(el) || el.contains(s); })) continue;
      seen.push(el);
      out.push({ el: el, w: r.width, h: r.height, cx: r.left + r.width / 2, cy: r.top + r.height / 2 });
    }
    return out;
  }
  function mainTitle() {
    var hs = deepAll('h1');
    for (var i = 0; i < hs.length; i++) {
      var r = rectOf(hs[i]);
      if (r.width > 0 && r.height > 0 && (hs[i].textContent || '').trim()) return hs[i];
    }
    return null;
  }


  // ---- The main Play button ----------------------------------------------------------------------
  // Same search as the Mac version (bridge.js heroPlay): hero block, then next to the title, then the top
  // big button alone in its row, then a round icon button without a label (newer logged-in layout).
  // Positions are in this frame's coordinates. Only class names, sizes and counts are reported.
  var RANK = { hero: 4, title: 3, top: 2, icon: 1 };
  function localFind() {
    var cands = playCandidates(), how = '', best = null;
    var scope = deepAll('.fullHero')[0];
    if (scope) {
      var area = 0;
      cands.forEach(function (c) { if (scope.contains(c.el) && c.w * c.h > area) { best = c; area = c.w * c.h; } });
      if (!(best && area >= 36 * 36)) best = null; else how = 'hero';
    }
    if (!best) {
      var h = mainTitle();
      if (h) {
        var hr = rectOf(h), px = hr.left, py = hr.top + hr.height / 2, nearD = 1e9, near = null;
        cands.forEach(function (c) {
          if (c.w < 36 || c.h < 36 || c.cx > px + 20 || Math.abs(c.cy - py) > 140) return;
          var d = Math.sqrt((c.cx - px) * (c.cx - px) + (c.cy - py) * (c.cy - py));
          if (d < nearD) { near = c; nearD = d; }
        });
        if (near && nearD <= 260) { best = near; how = 'title'; }
      }
    }
    if (!best) {
      var big = cands.filter(function (c) { return c.w >= 48 && c.h >= 48; }).sort(function (x, y) { return x.cy - y.cy; });
      var top = big[0];
      if (top && top.cy <= 900 && !big.some(function (o) { return o !== top && Math.abs(o.cy - top.cy) < 40; })) { best = top; how = 'top'; }
    }
    if (!best) {
      var icons = iconButtons().filter(function (c) { return c.w >= 56; }).sort(function (x, y) { return x.cy - y.cy; });
      var first = icons[0];
      if (first && first.cy <= 700 && !icons.some(function (o) { return o !== first && Math.abs(o.cy - first.cy) < 40; })) { best = first; how = 'icon'; }
    }
    var rs = roots();
    var diag = { view: innerWidth + 'x' + innerHeight, candidates: cands.length, icons: iconButtons().length,
                 fullHero: deepAll('.fullHero').length, h1: !!mainTitle(),
                 shadowRoots: rs.filter(function (r) { return !r.frame && r.root !== document; }).length,
                 sameOriginFrames: rs.filter(function (r) { return r.frame; }).length,
                 iframesAll: deepAll('iframe').length,
                 sample: cands.slice(0, 6).map(function (c) { return cls(c.el) + ' ' + Math.round(c.w) + 'x' + Math.round(c.h) + '@' + Math.round(c.cx) + ',' + Math.round(c.cy); }) };
    if (best && (best.cy > innerHeight || best.cy < 0)) {
      try { best.el.scrollIntoView({ block: 'center' }); } catch (e) {}
      var r = rectOf(best.el); best.cx = r.left + r.width / 2; best.cy = r.top + r.height / 2;
    }
    return { best: best ? { cx: best.cx, cy: best.cy, w: best.w, h: best.h } : null, how: how, el: best ? cls(best.el) : '', diag: diag };
  }
  // Frames from another address cannot be read from the main page, but our script runs inside them too.
  // So when this frame finds nothing, it asks its child frames (postMessage), each searches itself (and
  // its own children), and the answer is shifted by the frame's position. Answers are accepted only from
  // our own child frames; requests only from our parent.
  var asks = {}, askN = 0;
  function childFrames() {
    // Only frames of this document (and its shadow roots); a same-origin frame asks its own children.
    var out = [], rs = roots();
    rs.forEach(function (r) {
      if (r.frame) return;
      var fs = r.root.querySelectorAll('iframe, frame');
      for (var i = 0; i < fs.length; i++) { var b = rectOf(fs[i]); if (b.width > 0 && b.height > 0 && fs[i].contentWindow) out.push(fs[i]); }
    });
    return out;
  }
  function findAcross(cb, depth) {
    var res = localFind();
    res.depth = depth || 0;
    var kids = (depth || 0) < 4 ? childFrames() : [];
    if (res.best || !kids.length) return cb(res);
    var id = 'q' + (++askN) + '_' + Math.random().toString(36).slice(2, 8), got = [], done = false;
    function finish() {
      if (done) return; done = true; delete asks[id];
      got.sort(function (x, y) { return (RANK[y.how] || 0) - (RANK[x.how] || 0) || (y.best.w * y.best.h - x.best.w * x.best.h); });
      var pick = got[0];
      res.diag.childFrames = kids.length;
      res.diag.childAnswers = got.length + '/' + kids.length;
      if (pick) { res.best = pick.best; res.how = pick.how; res.el = pick.el; res.depth = pick.depth; res.diag.inFrame = pick.diag; }
      cb(res);
    }
    var answered = 0;
    asks[id] = function (frameEl, child) {
      answered++;
      if (child && child.best) {
        var fr = rectOf(frameEl), ox = fr.left + (frameEl.clientLeft || 0), oy = fr.top + (frameEl.clientTop || 0);
        child.best.cx += ox; child.best.cy += oy;
        got.push(child);
      }
      if (answered >= kids.length) finish();
    };
    asks[id].kids = kids;
    kids.forEach(function (f) { try { f.contentWindow.postMessage({ __sqFind: id, depth: (depth || 0) + 1 }, '*'); } catch (e) {} });
    setTimeout(finish, 1500);
  }
  window.addEventListener('message', function (ev) {
    var d = ev.data;
    if (!d || typeof d !== 'object') return;
    if (typeof d.__sqFind === 'string' && ev.source === window.parent && window.parent !== window) {
      findAcross(function (res) {
        try { window.parent.postMessage({ __sqFound: d.__sqFind, res: res }, '*'); } catch (e) {}
      }, Math.min(Number(d.depth) || 1, 4));
    } else if (typeof d.__sqFound === 'string' && asks[d.__sqFound]) {
      var kids = asks[d.__sqFound].kids, el = null;
      for (var i = 0; i < kids.length; i++) if (kids[i].contentWindow === ev.source) el = kids[i];
      if (el) asks[d.__sqFound](el, d.res);
    }
  });

  var api = {
    report: function () {
      var auth = {};
      try { auth = JSON.parse(window.__sqAuthState ? window.__sqAuthState() : '{}'); } catch (e) {}
      post({
        type: 'report',
        visibility: document.visibilityState,
        hidden: document.hidden,
        hasFocus: document.hasFocus(),
        view: innerWidth + 'x' + innerHeight,
        host: location.hostname,
        isHome: location.pathname === '/' || location.pathname === '',
        auth: auth,
        player: player(),
        audio: allAudio()
      });
    },
    // Does the page draw? Frames per second as the page sees them.
    frames: function () {
      var n = 0, t0 = performance.now();
      function step() { n++; if (performance.now() - t0 < 1000) requestAnimationFrame(step); else post({ type: 'frames', perSecond: n, visibility: document.visibilityState }); }
      requestAnimationFrame(step);
      setTimeout(function () { if (n === 0) post({ type: 'frames', perSecond: 0, visibility: document.visibilityState }); }, 1500);
    },
    // Can we read the user's data with the site's own session? Only "worked or not" goes back.
    api: function () {
      if (!window.__sqApi) return post({ type: 'api', ok: false, error: 'no_bridge' });
      window.__sqApi('/me').then(function (text) {
        var o = null;
        try { o = JSON.parse(text); } catch (e) {}
        if (o && o.__sqError) post({ type: 'api', ok: false, error: String(o.__sqError).slice(0, 40) });
        else post({ type: 'api', ok: !!o, hasId: !!(o && typeof o.id === 'number'), fields: o ? Object.keys(o).length : 0 });
      }, function () { post({ type: 'api', ok: false, error: 'exception' }); });
    },
    // The page's main Play button, for a real click (see findAcross below).
    findPlay: function () {
      findAcross(function (res) {
        if (!res.best) return post({ type: 'play-target', found: false, diag: res.diag });
        post({ type: 'play-target', found: true, how: res.how, x: Math.round(res.best.cx), y: Math.round(res.best.cy),
               size: Math.round(res.best.w) + 'x' + Math.round(res.best.h), el: res.el, frameDepth: res.depth || 0, diag: res.diag });
      });
    }
  };
  window.__sqSpike = api;

  // The app hears from the page as soon as it loads, and whenever the player changes (at most every 2 s).
  var last = '';
  function tick() {
    var p = player(), a = allAudio(), playing = a.some(function (x) { return !x.paused; });
    var s = JSON.stringify([p.state, p.hasTrack, playing, p.position >= 0 ? Math.floor(p.position / 5) : -1]);
    if (s === last) return;
    last = s;
    post({ type: 'tick', player: p, audioPlaying: playing, visibility: document.visibilityState });
  }
  var isTop = window.top === window;
  function start() {
    post({ type: 'loaded', frame: !isTop, visibility: document.visibilityState, view: innerWidth + 'x' + innerHeight });
    if (isTop) setInterval(tick, 2000);   // the player lives in the main page; frames only answer searches
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start); else start();
})();
