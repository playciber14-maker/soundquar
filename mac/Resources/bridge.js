// SoundQuar bridge: runs inside soundcloud.com.
// Since 0.8.0 the site never plays music: the app's own player does. This script only reads the state of the site's
// hidden player and reports it, so the app can pause it at once if it starts anyway. The only command is "pause";
// nothing here can start, seek, like or shuffle on the site.
// All site-specific selectors live in SEL, so they are easy to fix if the site changes.
(function () {
  if (window.__cumulus) return;

  var SEL = {
    play: '.playControls__play',
    badge: '.playbackSoundBadge',
    title: '.playbackSoundBadge__titleLink',
    artist: '.playbackSoundBadge__lightLink',
    art: '.playbackSoundBadge .sc-artwork span',
    passed: '.playbackTimeline__timePassed',
    duration: '.playbackTimeline__duration',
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

  var api = {
    // Only pausing: the app keeps the site silent. Any other name does nothing.
    command: function (name) {
      var p = q(SEL.play), playing = !!(p && p.classList.contains('playing'));
      if (name === 'pause' && playing && p) p.click();
      soon();                                  // report the new state as soon as the site shows it
    },
    resend: function () { last = ''; tick(); return 'ok'; },
    debug: function () { return JSON.stringify(readState()); }
  };
  window.__cumulus = api;

  // An old "start this track" request from SoundQuar 0.7 may still be stored: it is dropped, never carried out.
  try { sessionStorage.removeItem('__sqPlayPending'); } catch (e) {}

  var last = '';
  function tick() {
    watch();
    var s = readState(), j = JSON.stringify(s);
    if (j === last) return;
    last = j;
    try { window.webkit.messageHandlers.cumulus.postMessage(s); } catch (e) {}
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
