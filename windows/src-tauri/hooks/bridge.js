// SoundQuar bridge: runs inside soundcloud.com.
// Reads the player state and sends it to the app; executes playback commands.
// All site-specific selectors live in SEL, so they are easy to fix if the site changes.
// Windows port: same logic as the Mac bridge; messages go to the app through the one Tauri call the
// site is allowed (sq_post). Runs in the main page only (frames of the site have no player).
(function () {
  if (window.__cumulus) return;
  if (window.top !== window) return;

  function invokePost(m) {
    var j = JSON.stringify(m);
    if (j.length > 30000) m = { playResult: 'too_big' };
    return window.__TAURI_INTERNALS__.invoke('sq_post', { payload: m });   // may throw: no app behind the page
  }
  // A message nobody waits for an answer to (state, results). A refusal is not an error here.
  function sqPost(m) {
    var p = invokePost(m);
    if (p && p.catch) p.catch(function () {});
  }
  // A message whose answer matters (a click request): resolves when the app accepted it and carried it
  // out, rejects with the app's reason ("click_not_requested", "click_failed ...") otherwise. Since 0.6.2.
  function sqPostAck(m) {
    try { return Promise.resolve(invokePost(m)); } catch (e) { return Promise.reject(e); }
  }

  var SEL = {
    play: '.playControls__play',
    next: '.playControls__next',
    prev: '.playControls__prev',
    badge: '.playbackSoundBadge',
    title: '.playbackSoundBadge__titleLink',
    artist: '.playbackSoundBadge__lightLink',
    art: '.playbackSoundBadge .sc-artwork span',
    passed: '.playbackTimeline__timePassed',
    duration: '.playbackTimeline__duration',
    timeline: '.playbackTimeline__progressWrapper',
    like: '.playControls .playbackSoundBadge__like, .playControls .sc-button-like',
    shuffle: '.playControls .shuffleControl'          // class m-shuffling while on (checked 2026-11-29)
  };

  function q(s) { return document.querySelector(s); }

  function seconds(el) {
    if (!el) return 0;
    var m = (el.textContent || '').match(/\d+(?::\d+)+/);
    if (!m) return 0;
    return m[0].split(':').reduce(function (acc, p) { return acc * 60 + parseInt(p, 10); }, 0);
  }

  function clean(s) { return (s || '').replace(/\s+/g, ' ').replace(/^(Current track|Current artist):\s*/i, '').trim(); }

  function bigArt(url) { return url ? url.replace(/-t\d+x\d+\./, '-t500x500.') : ''; }

  function readState() {
    var s = { title: '', artist: '', artwork: '', url: '', duration: 0, position: 0, playing: false, liked: false, canLike: false,
              shuffle: false, canShuffle: false };

    var t = q(SEL.title), a = q(SEL.artist), art = q(SEL.art);
    if (t) {
      s.title = clean(t.getAttribute('title') || t.textContent);
      try { s.url = new URL(t.getAttribute('href'), location.origin).href.split('?')[0]; } catch (e) {}
    }
    if (a) s.artist = clean(a.getAttribute('title') || a.textContent);
    if (art) {
      var m = (art.style.backgroundImage || '').match(/url\(["']?([^"')]+)["']?\)/);
      if (m) s.artwork = bigArt(m[1]);
    }

    // Fallback: the Media Session the site may publish itself.
    var ms = navigator.mediaSession && navigator.mediaSession.metadata;
    if (!s.title && ms) {
      s.title = ms.title || '';
      s.artist = s.artist || ms.artist || '';
      if (!s.artwork && ms.artwork && ms.artwork.length) s.artwork = bigArt(ms.artwork[ms.artwork.length - 1].src);
    }

    s.position = seconds(q(SEL.passed));
    s.duration = seconds(q(SEL.duration));
    var p = q(SEL.play);
    s.playing = !!(p && p.classList.contains('playing'));
    var lk = q(SEL.like);
    s.canLike = !!lk;
    s.liked = !!(lk && lk.classList.contains('sc-button-selected'));
    var sh = q(SEL.shuffle);
    s.canShuffle = !!sh;
    s.shuffle = !!(sh && sh.classList.contains('m-shuffling'));
    return s;
  }

  // ---- Seek and like: a real click from the app on the hidden site player ------------------
  // The player is invisible and ignores the mouse (hide-site-player.css); for a moment it is made
  // clickable, the app is told where to click, then it goes back to ignoring the mouse.
  function playerClick(el, fx) {
    if (!el) return 'no_element';
    var root = document.documentElement;
    root.classList.add('sq-player-live');
    var r = el.getBoundingClientRect();
    if (r.width <= 0 || r.height <= 0) { root.classList.remove('sq-player-live'); return 'no_size ' + Math.round(r.width) + 'x' + Math.round(r.height); }
    var x = r.left + r.width * Math.min(0.995, Math.max(0.005, fx)), y = r.top + r.height / 2;
    var top = document.elementFromPoint(x, y);
    if (!top || !(top === el || el.contains(top))) {
      root.classList.remove('sq-player-live');
      var c = top ? top.tagName.toLowerCase() + '.' + String(top.className && top.className.baseVal !== undefined ? top.className.baseVal : (top.className || '')).split(/\s+/).slice(0, 2).join('.') : 'none';
      return 'covered ' + c;
    }
    clearTimeout(playerClick.t);
    playerClick.t = setTimeout(function () { root.classList.remove('sq-player-live'); }, 700);
    try { sqPost({ actionClick: [x, y] }); } catch (e) { return 'no_app'; }
    return 'ok';
  }

  function click(sel) {
    var el = q(sel);
    if (el && !el.classList.contains('disabled')) { el.click(); return true; }
    return false;
  }

  // ---- Start playback from the app ---------------------------------------------------------
  var PLAY_KEY = '__sqPlayPending';
  var PLAY_WINDOW_MS = 14000;

  function playDone(code) {
    try { sessionStorage.removeItem(PLAY_KEY); } catch (e) {}
    try { sqPost({ playResult: code }); } catch (e) {}
  }

  // Result codes: started | already_playing | no_button [candidates] | no_navigation | bad_url | host_not_allowed
  function normPath(p) {
    var s = String(p || '');
    try { s = decodeURIComponent(s); } catch (e) {}
    return s.toLowerCase().replace(/\/+$/, '') || '/';
  }


  // ---- Looking into embedded parts of the page ---------------------------------------------
  // The newer logged-in layout renders the page body inside an embedded frame or a shadow root,
  // which document.querySelectorAll does not see. These helpers walk the main document, every open
  // shadow root and every same-origin frame; rectOf() returns positions in main-window coordinates.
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
    return { left: r.left + o[0], top: r.top + o[1], width: r.width, height: r.height };
  }
  // Diagnostics only: frames (host and size, never the full address), shadow roots, canvases.
  function frameInfo() {
    var fr = [], shadows = 0, rs = roots();
    rs.forEach(function (x) { if (x.root !== document && !x.frame) shadows++; });
    var ifr = document.querySelectorAll('iframe, frame, canvas, embed, object');
    for (var i = 0; i < ifr.length && fr.length < 8; i++) {
      var el = ifr[i], r = el.getBoundingClientRect(), host = '';
      try { host = el.src ? new URL(el.src, location.href).host : ''; } catch (e) {}
      var same = false; try { same = !!el.contentDocument; } catch (e) {}
      fr.push(el.tagName.toLowerCase() + (host ? ' ' + host : '') + (same ? ' same' : '') + ' ' + Math.round(r.width) + 'x' + Math.round(r.height) + '@' + Math.round(r.left) + ',' + Math.round(r.top));
    }
    return { roots: rs.length, shadows: shadows, embeds: fr };
  }
  // Diagnostics only: which element is on top at points of a coarse grid (tag + first classes).
  function gridSample() {
    var seen = {}, out = [];
    for (var y = 1; y < 8; y++) for (var x = 1; x < 6; x++) {
      var el = document.elementFromPoint(innerWidth * x / 6, innerHeight * y / 8);
      if (!el) continue;
      var c = el.className && el.className.baseVal !== undefined ? el.className.baseVal : el.className;
      var k = el.tagName.toLowerCase() + '.' + String(c || '').trim().split(/\s+/).slice(0, 2).join('.');
      if (!seen[k]) { seen[k] = 1; out.push(k); }
    }
    return out.slice(0, 15);
  }

  // startPath: where the site was when the request was made (kept across a full page load).
  function runPlay(target, startedAt, startPath) {
    var u;
    try { u = new URL(target, location.origin); } catch (e) { return playDone('bad_url'); }
    if (!/(^|\.)soundcloud\.com$/.test(u.hostname)) return playDone('host_not_allowed');
    var wantPath = u.pathname;
    // "#sq-row=/artist/track" on a playlist address: start that track from the playlist's own track list,
    // so the site queues the rest of the playlist after it, in order.
    var rowPath = '';
    var rm = /^#sq-row=(.+)$/.exec(u.hash || '');
    if (rm) { try { rowPath = decodeURIComponent(rm[1]); } catch (e) { rowPath = rm[1]; } }
    var windowMs = rowPath ? 24000 : PLAY_WINDOW_MS;     // a long playlist loads its rows 15 at a time

    // ---- Finding the main Play button -------------------------------------------------------
    // The site's markup differs between layouts, so the button is found by MEANING, in this order:
    //  1. inside the page's hero block (.fullHero), the largest Play button;
    //  2. the Play button sitting to the left of the page title (h1);
    //  3. the topmost big Play button, but only if it is alone in its row (a row of equal buttons is a
    //     carousel of recommendations, for example on a "track not found" page, and is never pressed).
    // Buttons inside the bottom player are always ignored.
    function cls(el) {
      var c = el.className && el.className.baseVal !== undefined ? el.className.baseVal : el.className;
      return el.tagName.toLowerCase() + '.' + String(c).trim().split(/\s+/).slice(0, 3).join('.');
    }
    function labelOf(el) { return (el.getAttribute('title') || el.getAttribute('aria-label') || '').trim(); }
    function playCandidates() {
      var seen = [], out = [];
      var list = deepAll('.sc-button-play, a.playButton, button.playButton, [title], [aria-label]');
      for (var i = 0; i < list.length; i++) {
        var el = list[i];
        if (el.closest('.playControls') || seen.indexOf(el) >= 0) continue;
        var isClassBtn = el.matches('.sc-button-play, a.playButton, button.playButton');
        var lab = labelOf(el);
        if (!isClassBtn && !/^(play|pause)\b/i.test(lab)) continue;
        // Unavailable / disabled buttons (deleted or blocked tracks) are never pressed.
        if (/unavailable|disabled/i.test(lab) || /disabled/i.test(String(el.className && el.className.baseVal !== undefined ? el.className.baseVal : el.className)) ||
            el.getAttribute('aria-disabled') === 'true' || el.disabled) continue;
        var r = rectOf(el);
        if (r.width <= 0 || r.height <= 0) continue;
        seen.push(el);
        out.push({ el: el, label: lab, w: r.width, h: r.height, cx: r.left + r.width / 2, cy: r.top + r.height / 2 });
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
    function heroPlay() {
      var cands = playCandidates();
      var scope = deepAll('.fullHero')[0];
      if (scope) {
        var best = null, area = 0;
        cands.forEach(function (c) { if (scope.contains(c.el) && c.w * c.h > area) { best = c.el; area = c.w * c.h; } });
        if (best && area >= 36 * 36) return best;
      }
      var h = mainTitle();
      if (h) {
        var hr = rectOf(h), px = hr.left, py = hr.top + hr.height / 2;
        var near = null, nearD = 1e9;
        cands.forEach(function (c) {
          if (c.w < 36 || c.h < 36 || c.cx > px + 20 || Math.abs(c.cy - py) > 140) return;
          var d = Math.sqrt((c.cx - px) * (c.cx - px) + (c.cy - py) * (c.cy - py));
          if (d < nearD) { near = c.el; nearD = d; }
        });
        if (near && nearD <= 260) return near;
      }
      var big = cands.filter(function (c) { return c.w >= 48 && c.h >= 48; }).sort(function (x, y) { return x.cy - y.cy; });
      var top = big[0];
      if (top && top.cy <= 900 && !big.some(function (o) { return o !== top && Math.abs(o.cy - top.cy) < 40; })) return top.el;
      // 4. The newer logged-in layout: the hero Play is a big round icon button without a label.
      //    Taken only if it is the topmost such button and alone in its row (the row of round action
      //    buttons under the waveform has several equal ones side by side, so it never qualifies).
      var icons = iconButtons().filter(function (c) { return c.w >= 56; }).sort(function (x, y) { return x.cy - y.cy; });
      var first = icons[0];
      if (first && first.cy <= 700 && !icons.some(function (o) { return o !== first && Math.abs(o.cy - first.cy) < 40; })) return first.el;
      return null;
    }
    // Round/square clickable things with an icon inside (no label needed), outside the bottom player.
    function iconButtons() {
      var out = [], seen = [];
      var list = deepAll('button, a, [role="button"]');
      for (var i = 0; i < list.length; i++) {
        var el = list[i];
        if (el.closest('.playControls')) continue;
        var r = rectOf(el);
        if (r.width < 40 || r.width > 170 || r.height < 40) continue;
        var ratio = r.width / r.height;
        if (ratio < 0.85 || ratio > 1.18 || !el.querySelector('svg')) continue;
        if (el.querySelector('img')) continue;   // avatars and artwork links are pictures, not icons
        var lab = labelOf(el);
        if (/unavailable|disabled/i.test(lab) || /disabled/i.test(String(el.className && el.className.baseVal !== undefined ? el.className.baseVal : el.className)) ||
            el.getAttribute('aria-disabled') === 'true' || el.disabled) continue;
        if (seen.some(function (s) { return s.contains(el) || el.contains(s); })) continue;
        seen.push(el);
        out.push({ el: el, label: lab, w: r.width, h: r.height, cx: r.left + r.width / 2, cy: r.top + r.height / 2 });
      }
      return out;
    }
    function describeDom() {   // class names, labels and sizes only (no page text), to diagnose a miss
      var h = mainTitle();
      function pos(el) { var r = rectOf(el); return Math.round(r.width) + 'x' + Math.round(r.height) + '@' + Math.round(r.left) + ',' + Math.round(r.top); }
      return JSON.stringify({
        visibility: document.visibilityState,
        ready: document.readyState,
        pageAgeMs: Math.round(performance.now()),     // time since this page began to load
        dpr: window.devicePixelRatio,
        view: innerWidth + 'x' + innerHeight,
        elements: document.getElementsByTagName('*').length,
        overlays: bigOverlays(),
        playButtonsAll: deepAll('.sc-button-play, .playButton').length,
        fullHero: deepAll('.fullHero').length,
        frames: frameInfo(),
        h1: h ? cls(h) + ' ' + pos(h) : null,
        candidates: playCandidates().slice(0, 8).map(function (c) {
          return cls(c.el) + ' [' + (c.label.split(/\s+/)[0] || '') + '] ' + Math.round(c.w) + 'x' + Math.round(c.h) + '@' + Math.round(c.cx) + ',' + Math.round(c.cy);
        }),
        headings: deepAll('h1, h2, [role="heading"]').length,
        grid: gridSample(),
        // Big clickable elements: tag, first classes, test id, first word of the label, icon/picture, size@centre.
        big: bigClickables().slice(0, 12)
      });
    }
    // Big fixed or sticky layers over the page (a cookie banner, a sign-in or consent screen): class names,
    // sizes and stacking only, no text.
    function bigOverlays() {
      var out = [];
      try {
        var all = document.querySelectorAll('body *'), area = innerWidth * innerHeight;
        for (var i = 0; i < all.length && i < 4000 && out.length < 5; i++) {
          var el = all[i];
          if (el.closest('.playControls')) continue;
          var cs = getComputedStyle(el);
          if (cs.position !== 'fixed' && cs.position !== 'sticky') continue;
          var r = el.getBoundingClientRect();
          if (r.width * r.height < area * 0.25) continue;
          out.push(cls(el) + ' ' + Math.round(r.width) + 'x' + Math.round(r.height) + '@' + Math.round(r.left) + ',' + Math.round(r.top) + ' z=' + cs.zIndex + ' ' + cs.position);
        }
      } catch (e) {}
      return out;
    }
    // What is on top at the button's centre: "self", or the class names of the thing covering it (for a
    // button inside an embedded frame this is the frame itself, which is normal).
    function topAt(btn) {
      try {
        var r = rectOf(btn), top = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
        if (!top) return 'none';
        return (top === btn || btn.contains(top)) ? 'self' : cls(top);
      } catch (e) { return 'err'; }
    }
    // Whether the page itself has the sign-in data it sends to its own API: two booleans, never the values.
    function authTail() {
      try { return ' auth=' + (window.__sqAuthState ? window.__sqAuthState() : '{}'); } catch (e) { return ''; }
    }
    function bigClickables() {
      var out = [], list = deepAll('button, a, [role="button"]');
      for (var i = 0; i < list.length && out.length < 40; i++) {
        var el = list[i];
        if (el.closest('.playControls')) continue;
        var r = rectOf(el);
        if (r.width < 40 || r.height < 40 || r.top > 1000) continue;
        var lab = labelOf(el).split(/\s+/)[0] || '';
        var tid = el.getAttribute('data-testid') || '';
        out.push(cls(el) + (tid ? ' #' + tid : '') + ' [' + lab + ']' + (el.querySelector('svg') ? ' svg' : '') +
                 (el.querySelector('img') ? ' img' : '') + ' ' + Math.round(r.width) + 'x' + Math.round(r.height) +
                 '@' + Math.round(r.left + r.width / 2) + ',' + Math.round(r.top + r.height / 2));
      }
      return out;
    }
    // Is the bottom player on the wanted track (and playing)?
    function playerOn() {
      var s = readState(), p = '';
      try { p = new URL(s.url || '', location.origin).pathname; } catch (e) {}
      return { same: !!s.url && normPath(p) === normPath(wantPath), playing: s.playing };
    }
    // Are we on the target page? Paths are compared ignoring case, %-encoding and a trailing slash.
    // If the site sent us to a different address (renamed track: it redirects to the new address),
    // the path has moved away from where we started, which also counts: no one else navigates the
    // hidden site while a native page covers it.
    function navInfo() {   // yes/no flags and counts only, never the addresses (they are listening history)
      var cur = normPath(location.pathname), want = normPath(wantPath);
      var cs = cur.split('/'), ws = want.split('/');
      return JSON.stringify({
        changed: cur !== normPath(startPath), equal: cur === want, rawEqual: location.pathname === wantPath,
        segments: cs.length - 1 + '/' + (ws.length - 1), sameFirst: cs[1] === ws[1],
        visibility: document.visibilityState
      });
    }
    function onTarget() {
      var cur = normPath(location.pathname);
      return cur === normPath(wantPath) || cur !== normPath(startPath);
    }
    // After the click, success is reported only once the bottom player is really playing (and, for a
    // single track, has that track). Otherwise the click hit the wrong thing and the reason is logged.
    // The click itself is made by the APP as a real mouse click at the button's position: the newer
    // layout (a MUI page inside a same-origin frame) ignores script clicks. If the player does not start
    // within 2.5 s, a script click sequence is tried once as a fallback (older layouts accept it).
    // Success is reported only once the player really plays: the wanted track, or playback that is new
    // since the click (a playlist has no single track to compare; a renamed track's address differs).
    function confirm(btn, since, before, how, ack) {
      var p = playerOn(), url = readState().url;
      var fresh = !before.playing || url !== before.url;
      if (p.playing && (p.same || fresh)) return playDone('started');
      var waited = Date.now() - since;
      if (how === 'native' && waited >= 2500) { scriptClick(btn); how = 'native+script'; }
      if (waited < 6000) return void setTimeout(function () { confirm(btn, since, before, how, ack); }, 300);
      playDone('not_started ' + JSON.stringify({ pressed: cls(btn), how: how, ack: ack, topAt: topAt(btn), sinceStartMs: Date.now() - startedAt, player: p }) +
               ' ' + describeDom() + ' ' + navInfo() + authTail());
    }
    function scriptClick(el) {
      var win = (el.ownerDocument && el.ownerDocument.defaultView) || window, r = el.getBoundingClientRect();
      var o = { bubbles: true, cancelable: true, composed: true, view: win, button: 0, buttons: 1,
                clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 };
      try { el.dispatchEvent(new win.PointerEvent('pointerdown', o)); } catch (e) {}
      try { el.dispatchEvent(new win.MouseEvent('mousedown', o)); } catch (e) {}
      o.buttons = 0;
      try { el.dispatchEvent(new win.PointerEvent('pointerup', o)); } catch (e) {}
      try { el.dispatchEvent(new win.MouseEvent('mouseup', o)); } catch (e) {}
      el.click();
    }
    // Asks the app for a real click at the element's centre (main-window CSS pixels) and waits for its
    // answer: done(true, 'ok') once the app carried the click out; done(false, reason) if the point is off
    // screen, the app cannot be reached or it refused (no permission, permission used up or expired, the
    // DevTools call failed). Before 0.6.2 a refusal was not noticed and the click counted as made.
    function nativeClick(el, done) {
      var r = rectOf(el), x = r.left + r.width / 2, y = r.top + r.height / 2;
      if (x < 0 || y < 0 || x > innerWidth || y > innerHeight) return done(false, 'off_screen');
      var settled = false;
      function finish(ok, why) { if (settled) return; settled = true; done(ok, why); }
      var guard = setTimeout(function () { finish(false, 'no_answer'); }, 5000);
      sqPostAck({ playClick: [x, y] }).then(
        function () { clearTimeout(guard); finish(true, 'ok'); },
        function (e) { clearTimeout(guard); finish(false, 'refused ' + String((e && e.message) || e).replace(/\s+/g, ' ').slice(0, 60)); }
      );
    }
    var isTrackPath = !/\/sets\//.test(wantPath) && normPath(wantPath).split('/').length === 3;
    // The row of the wanted track in the playlist's list. Its Play button appears only while the row is
    // hovered (the site adds the class "hover" on mouseover), so the row is given a mouseover first.
    // A row not loaded yet: the list is scrolled to its end, the site then loads the next rows.
    var lastLoad = 0;
    function rowPlay() {
      var items = deepAll('.trackList__item');
      for (var i = 0; i < items.length; i++) {
        var a = items[i].querySelector('.trackItem__trackTitle');
        if (!a) continue;
        var p = '';
        try { p = new URL(a.getAttribute('href') || '', location.origin).pathname; } catch (e) {}
        if (normPath(p) !== normPath(rowPath)) continue;
        var item = items[i].querySelector('.trackItem') || items[i];
        try { items[i].scrollIntoView({ block: 'center' }); } catch (e) {}
        try { item.dispatchEvent(new MouseEvent('mouseover', { bubbles: true })); } catch (e) {}
        if (!item.classList.contains('hover')) item.classList.add('hover');
        var btn = item.querySelector('.sc-button-play, .playButton');
        if (btn && rectOf(btn).width > 0) return btn;
        return null;
      }
      if (items.length && Date.now() - lastLoad > 400) {
        lastLoad = Date.now();
        try { items[items.length - 1].scrollIntoView({ block: 'end' }); } catch (e) {}
      }
      return null;
    }
    function attempt() {
      var onPage = onTarget();
      if (onPage && isTrackPath) {
        var now = playerOn();
        if (now.same && now.playing) return playDone('already_playing');
      }
      var found = onPage ? (rowPath ? rowPlay() : heroPlay()) : null;
      // Right after the switch the previous page may still be shown: its button counts only once the
      // page title differs from the starting page's (or after 1.5 s, for two tracks with one name).
      if (found && navigated && Date.now() - startedAt < 1500) {
        var t = mainTitle();
        if (!t || (t.textContent || '').trim() === startTitle) found = null;
      }
      if (found) {
        // Press the button itself, not an icon or span inside it.
        var btn = found.closest('button, a, [role="button"]') || found;
        if (btn !== found && FRAME_OFF && FRAME_OFF.get(found)) FRAME_OFF.set(btn, FRAME_OFF.get(found));
        if (/^pause\b/i.test(labelOf(btn) || labelOf(found))) return playDone('already_playing');
        var before = readState();
        if (rectOf(btn).top + rectOf(btn).height > innerHeight) { try { btn.scrollIntoView({ block: 'center' }); } catch (e) {} }
        return void nativeClick(btn, function (ok, why) {
          var how = ok ? 'native' : 'script';
          if (!ok) scriptClick(btn);                 // the real click was not made: the script click is the only one
          setTimeout(function () { confirm(btn, Date.now(), before, how, why); }, 300);
        });
      }
      if (Date.now() - startedAt < windowMs) return void setTimeout(attempt, 150);
      if (rowPath && onPage) return playDone('no_row ' + deepAll('.trackList__item').length + authTail());
      playDone((onPage ? 'no_button ' + describeDom() + ' ' + navInfo() : 'no_navigation ' + navInfo()) + authTail());
    }

    // Title of the page we start from (kept in memory only, to tell the old page from the new one).
    var startTitleEl = mainTitle(), startTitle = startTitleEl ? (startTitleEl.textContent || '').trim() : '';
    var navigated = normPath(location.pathname) !== normPath(wantPath);
    if (navigated) {
      var a = document.createElement('a');
      a.href = u.pathname + u.search;
      a.style.display = 'none';
      document.body.appendChild(a); a.click(); a.remove();
      setTimeout(attempt, 150);
    } else {
      attempt();
    }
  }

  var api = {
    command: function (name) {
      var p = q(SEL.play), playing = !!(p && p.classList.contains('playing'));
      switch (name) {
        case 'play': if (!playing) click(SEL.play); break;
        case 'pause': if (playing) click(SEL.play); break;
        case 'toggle': click(SEL.play); break;
        case 'next': click(SEL.next); break;
        case 'previous': click(SEL.prev); break;
      }
      soon();                                  // report the new state as soon as the site shows it
    },
    resend: function () { last = ''; tick(); return 'ok'; },
    // Starts a track or playlist from the app. The work continues even if the site does a full page
    // load (the target is kept in sessionStorage), and the result is posted back to the app.
    playUrl: function (target) {
      var now = Date.now(), from = location.pathname;
      try { sessionStorage.setItem(PLAY_KEY, JSON.stringify({ t: String(target), at: now, from: from })); } catch (e) {}
      runPlay(String(target), now, from);
      return 'queued';
    },
    seekTo: function (fraction) { return playerClick(q(SEL.timeline), Number(fraction) || 0); },
    toggleLike: function () { return playerClick(q(SEL.like), 0.5); },
    // Shuffle on or off. The site's button takes a script click (checked logged out); if it did not switch
    // a moment later, the app is asked for a real click (allowed only right after the app's own request).
    setShuffle: function (on) {
      var el = q(SEL.shuffle);
      if (!el) return 'no_element';
      function isOn() { var e = q(SEL.shuffle); return !!(e && e.classList.contains('m-shuffling')); }
      if (isOn() === !!on) { soon(); return 'ok'; }
      el.click();
      setTimeout(function () {
        if (isOn() !== !!on) playerClick(q(SEL.shuffle), 0.5);
        soon();
      }, 250);
      return 'ok';
    },
    debug: function () { return JSON.stringify(readState()); }
  };
  window.__cumulus = api;

  // ---- Reading data for the app (apiGet) -----------------------------------------------------
  // The app asks for an api-v2 path (answered with the site's own session by api-bridge.js) or a waveform
  // file. The answer goes back in pieces: one message is limited to 32 KB. A piece never ends in the middle
  // of a surrogate pair (a lone half would make the message invalid). Only the app's own window can start
  // this (the Rust side checks the target); the answer is data for the app, never run as code.
  var CHUNK = 8000, MAX_TEXT = 8000000;
  function sendFail(id, code) { try { sqPost({ apiResult: id, error: String(code).slice(0, 40) }); } catch (e) {} }
  function sendText(id, text) {
    text = String(text);
    if (text.length > MAX_TEXT) return sendFail(id, 'too_big');
    var parts = [], at = 0;
    while (at < text.length) {
      var end = Math.min(text.length, at + CHUNK), c = text.charCodeAt(end - 1);
      if (end < text.length && c >= 0xD800 && c <= 0xDBFF) end--;
      parts.push(text.slice(at, end)); at = end;
    }
    if (!parts.length) parts.push('');
    for (var i = 0; i < parts.length; i++) {
      try { sqPost({ apiResult: id, i: i, n: parts.length, data: parts[i] }); } catch (e) { return; }
    }
  }
  window.__sqFetch = function (id, target, kind) {
    function fail(code) { sendFail(id, code); }
    function done(text) { return sendText(id, text); }
    try {
      if (kind === 'wave') {
        fetch(target, { credentials: 'omit' }).then(function (r) { return r.ok ? r.text().then(done) : fail('http_' + r.status); }, function () { fail('network'); });
      } else if (!window.__sqApi) {
        fail('no_bridge');
      } else {
        window.__sqApi(target).then(function (text) {
          var o = null;
          if (text.length < 200) { try { o = JSON.parse(text); } catch (e) {} }
          if (o && o.__sqError) fail(o.__sqError); else done(text);
        }, function () { fail('exception'); });
      }
    } catch (e) { fail('exception'); }
    return 'queued';
  };

  // The app writes to the account what the site's own buttons write: a played track (play-history), a like, and the user's own
  // playlists (0.14.0: a new one, or the whole list of tracks of one). The page-side functions (api-bridge.js) take only numbers,
  // a title and yes/no; the Rust side checks the shape of the call again. The answer goes back the same way as an apiGet answer:
  // "ok", what the site says about a new playlist, or an error code.
  window.__sqWrite = function (id, op, a, b, on) {
    function fail(code) { sendFail(id, code); }
    try {
      var p = op === 'play' ? (window.__sqRecordPlay && window.__sqRecordPlay(a))
        : op === 'like' ? (window.__sqLike && window.__sqLike(a, b, on === true))
        : op === 'newPlaylist' ? (window.__sqNewPlaylist && window.__sqNewPlaylist(a, on !== false, b))
        : op === 'setTracks' ? (window.__sqSetPlaylistTracks && window.__sqSetPlaylistTracks(a, b)) : null;
      if (!p) { fail('no_bridge'); return 'queued'; }
      p.then(function (text) {
        if (text === 'ok') return sendText(id, 'ok');
        var o = null;
        try { o = JSON.parse(text); } catch (e) {}
        if (!o || typeof o !== 'object') return fail('failed');
        if (o.__sqError) return fail(o.__sqError);
        if (op === 'setTracks') return sendText(id, 'ok');
        if (op !== 'newPlaylist') return fail('failed');
        var u = o.user || {};
        sendText(id, JSON.stringify({
          id: o.id, title: o.title, track_count: o.track_count, public: o.public, sharing: o.sharing, user_id: o.user_id,
          permalink_url: o.permalink_url, artwork_url: o.artwork_url, is_album: o.is_album, user: { id: u.id, username: u.username }
        }));
      }, function () { fail('exception'); });
    } catch (e) { fail('exception'); }
    return 'queued';
  };

  // If the site reloaded the page while a play request was pending, carry on in the new document.
  try {
    var pending = JSON.parse(sessionStorage.getItem(PLAY_KEY) || 'null');
    if (pending && Date.now() - pending.at < (/#sq-row=/.test(pending.t) ? 24000 : PLAY_WINDOW_MS)) {
      setTimeout(function () { runPlay(pending.t, pending.at, pending.from || ''); }, 300);
    } else if (pending) {
      sessionStorage.removeItem(PLAY_KEY);
    }
  } catch (e) {}

  var last = '';
  function tick() {
    watch();
    var s = readState(), j = JSON.stringify(s);
    if (j === last) return;
    last = j;
    try { sqPost(s); } catch (e) {}
  }
  // A few quick looks right after a command (the site updates its button a moment after the click).
  function soon() { [40, 120, 300, 700].forEach(function (ms) { setTimeout(tick, ms); }); }
  // And whenever the site's player changes its buttons or track (class or content changes), not only once a second.
  var watched = null, queued = false;
  function watch() {
    var root = q('.playControls');
    if (!root || root === watched || !window.MutationObserver) return;
    watched = root;
    new MutationObserver(function () {
      if (queued) return;
      queued = true;
      setTimeout(function () { queued = false; tick(); }, 30);
    }).observe(root, { subtree: true, childList: true, attributes: true, attributeFilter: ['class', 'title', 'href'] });
  }
  setInterval(tick, 1000);
})();
