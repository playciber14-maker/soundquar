// SoundQuar W6f: keeps <style id="cumulus-style"> up to date in every soundcloud.com frame: the page part in the top
// document, the frame part inside SoundCloud's own frames. In the top document it also marks <html> with .sq-v2 while
// the logged-in layout frame is there (the themes style it then). The CSS comes only from the app's own window.
(function () {
  if (!/(^|\.)soundcloud\.com$/.test(location.hostname)) return;
  if (window.__sqApplyStyle) return;
  var top = window.top === window;
  var last = null;
  function apply(pageCSS, frameCSS) {
    last = [pageCSS, frameCSS];
    var c = top ? pageCSS : frameCSS;
    var s = document.getElementById('cumulus-style');
    if (!s) { s = document.createElement('style'); s.id = 'cumulus-style'; (document.head || document.documentElement).appendChild(s); }
    if (s.textContent !== c) s.textContent = c;
    if (top) pushToFrames();
  }
  function pushToFrames() {
    if (!last) return;
    document.querySelectorAll('iframe').forEach(function (f) {
      try { f.contentWindow.__sqApplyStyle && f.contentWindow.__sqApplyStyle(last[0], last[1]); } catch (e) {}
    });
  }
  window.__sqApplyStyle = apply;
  if (top) {
    var mark = function () {
      var v2 = !!document.querySelector('iframe[class*="webiIframeV2"]');
      document.documentElement.classList.toggle('sq-v2', v2);
      pushToFrames();   // frames that loaded after the last change get the stylesheet too
    };
    document.addEventListener('DOMContentLoaded', mark);
    setInterval(mark, 1000);
  }
})();
