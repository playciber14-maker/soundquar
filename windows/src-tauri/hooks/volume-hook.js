// SoundQuar volume. Injected at document start on soundcloud.com (every frame of the site).
//
// The site's own volume slider lives in its player, which SoundQuar hides, and it was found set to 13%
// on the user's account. So SoundQuar's slider drives the sound directly: the volume of the site's
// sound elements = SoundQuar's value (0...1). The site still reads back its own value when it asks,
// so nothing on the site breaks. (A Web Audio amplifier above 100% was tried and measured: in WebKit
// the site's sound bypasses it, so it was removed. A browser element cannot be louder than 1.)
// The app's value is kept in this site's localStorage (key __sqVolume), so it survives page loads.
(function () {
  if (window.__sqVolumeInstalled) return;
  window.__sqVolumeInstalled = true;
  if (!/(^|\.)soundcloud\.com$/.test(location.hostname)) return;

  var desc = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'volume');
  if (!desc || !desc.get || !desc.set) return;

  function clamp(x) { x = Number(x); return isFinite(x) ? Math.max(0, Math.min(1, x)) : 1; }

  var app = { v: 0.15, muted: false };
  try {
    var saved = JSON.parse(localStorage.getItem('__sqVolume') || 'null');
    if (saved && saved.direct && typeof saved.v === 'number') app = { v: clamp(saved.v), muted: !!saved.muted };
  } catch (e) {}

  var els = [];                       // the site's sound elements (most recent last, at most 12)
  var siteVol = new WeakMap();        // what the site asked for, per element (only read back to the site)
  var contexts = 0, sources = 0;      // diagnostics: does the site use Web Audio?

  function apply(el) {
    try { desc.set.call(el, app.muted ? 0 : app.v); } catch (e) {}
  }
  function track(el) {
    if (els.indexOf(el) >= 0) return;
    if (!siteVol.has(el)) siteVol.set(el, clamp(desc.get.call(el)));
    els.push(el);
    if (els.length > 12) els.shift();
    apply(el);
  }

  Object.defineProperty(HTMLMediaElement.prototype, 'volume', {
    configurable: true,
    enumerable: desc.enumerable,
    get: function () { return siteVol.has(this) ? siteVol.get(this) : desc.get.call(this); },
    set: function (x) { siteVol.set(this, clamp(x)); track(this); apply(this); }
  });

  var play = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function () {
    try { track(this); } catch (e) {}
    return play.apply(this, arguments);
  };

  // Diagnostics only: count the site's own Web Audio use.
  ['AudioContext', 'webkitAudioContext'].forEach(function (name) {
    var C = window[name];
    if (typeof C !== 'function') return;
    var W = function () { contexts++; return new (Function.prototype.bind.apply(C, [null].concat([].slice.call(arguments))))(); };
    W.prototype = C.prototype;
    try { window[name] = W; } catch (e) {}
    var mes = C.prototype.createMediaElementSource;
    if (mes) C.prototype.createMediaElementSource = function () { sources++; return mes.apply(this, arguments); };
  });

  // Read-only check for tests and diagnostics: numbers only.
  window.__sqVolumeDebug = function () {
    return JSON.stringify({ app: app.v, muted: app.muted,
                            site: els.map(function (e) { return +(siteVol.has(e) ? siteVol.get(e) : 1).toFixed(2); }),
                            element: els.map(function (e) { return +desc.get.call(e).toFixed(2); }) });
  };

  // Called by the app (v from 0 to 1). Also passes the value on to the site's other same-origin frames.
  window.__sqSetVolume = function (v, muted, fromParent) {
    app = { v: clamp(v), muted: !!muted };
    try { localStorage.setItem('__sqVolume', JSON.stringify({ v: app.v, muted: app.muted, direct: true })); } catch (e) {}
    els.forEach(apply);
    var playing = els.filter(function (e) { return !e.paused; });
    var last = playing.length ? playing[playing.length - 1] : els[els.length - 1];
    var info = { elements: els.length, playing: playing.length, contexts: contexts, mediaSources: sources, frames: 0,
                 site: last ? +(siteVol.has(last) ? siteVol.get(last) : 1).toFixed(2) : null };
    if (!fromParent) {
      for (var i = 0; i < window.frames.length; i++) {
        try {
          var f = window.frames[i];
          if (f.__sqSetVolume) {
            var sub = JSON.parse(f.__sqSetVolume(v, muted, true));
            info.frames++; info.elements += sub.elements; info.playing += sub.playing;
            info.contexts += sub.contexts; info.mediaSources += sub.mediaSources;
            if (info.site === null) info.site = sub.site;
          }
        } catch (e) {}
      }
    }
    return JSON.stringify(info);
  };
})();
