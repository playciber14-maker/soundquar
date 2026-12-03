// SoundQuar API path logger (port of the Mac app's debug-hook.js). Reports request PATHS (ids scrubbed), parameter NAMES
// and response KEY NAMES of the site's own API calls. Never values, headers, tokens or cookies. It does nothing unless
// the option is on (window.__sqDebugApi, set by the app); Rust checks the option again and writes the log.
(function () {
  if (!/(^|\.)soundcloud\.com$/.test(location.hostname)) return;
  if (window.__sqDebugHooked) return;
  window.__sqDebugHooked = true;
  function on() { try { return !!(window.top.__sqDebugApi || window.__sqDebugApi); } catch (e) { return !!window.__sqDebugApi; } }
  function scrub(p) { return p.replace(/([\/:])\d{3,}/g, '$1{id}'); }
  function shape(o, d) {
    if (o === null || typeof o !== 'object') return typeof o;
    if (Array.isArray(o)) return o.length ? [shape(o[0], d)] : [];
    if (d <= 0) return 'obj';
    var r = {};
    Object.keys(o).slice(0, 70).forEach(function (k) { r[k] = shape(o[k], d - 1); });
    return r;
  }
  function send(m) {
    m.type = 'apilog';
    try { window.__TAURI_INTERNALS__.invoke('sq_post', { payload: m }); return; } catch (e) {}
    try { window.top.postMessage({ __sqApiLog: m }, '*'); } catch (e) {}
  }
  if (window.top === window) {
    window.addEventListener('message', function (e) {
      var d = e.data;
      if (!d || !d.__sqApiLog || !/(^|\.)soundcloud\.com$/.test(new URL(e.origin).hostname)) return;
      try { window.__TAURI_INTERNALS__.invoke('sq_post', { payload: d.__sqApiLog }); } catch (x) {}
    });
  }
  function isApi(u) { return /(^|\.)soundcloud\.com$/.test(u.hostname) && /^(api|graph)/.test(u.hostname); }
  function gqlInfo(body) {
    try {
      var b = typeof body === 'string' ? JSON.parse(body) : null;
      if (!b) return null;
      var list = Array.isArray(b) ? b : [b];
      return list.map(function (x) {
        var op = x.operationName || ((String(x.query || '').match(/^\s*(query|mutation)\s+(\w+)/) || [])[2]) || '?';
        return op + '(' + Object.keys(x.variables || {}).sort().join(',') + ')';
      }).join('+');
    } catch (e) { return null; }
  }
  function report(method, u, status, text, op) {
    var m = { method: method, host: u.hostname, path: scrub(u.pathname) + (op ? '#' + op : ''), status: status,
              params: Array.from(u.searchParams.keys()).filter(function (k) { return k !== 'client_id'; }) };
    try { m.shape = JSON.stringify(shape(JSON.parse(text), 4)).slice(0, 6000); } catch (e) {}
    send(m);
  }
  var of = window.fetch;
  window.fetch = function (input, init) {
    var p = of.apply(this, arguments);
    try {
      if (on()) {
        var url = typeof input === 'string' ? input : (input && input.url) || '';
        var u = new URL(url, location.href);
        if (isApi(u)) {
          var method = (init && init.method) || (input && input.method) || 'GET';
          var op = /^graph/.test(u.hostname) ? gqlInfo(init && init.body) : null;
          p.then(function (res) { res.clone().text().then(function (t) { report(method, u, res.status, t, op); }); }).catch(function () {});
        }
      }
    } catch (e) {}
    return p;
  };
  var oo = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url) {
    try {
      var u = new URL(url, location.href);
      if (isApi(u)) {
        this.__sqGraph = /^graph/.test(u.hostname);
        this.addEventListener('loadend', function () {
          if (!on()) return;
          var t = ''; try { t = this.responseType === '' || this.responseType === 'text' ? this.responseText : ''; } catch (e) {}
          report(method, u, this.status, t, this.__sqOp);
        });
      }
    } catch (e) {}
    return oo.apply(this, arguments);
  };
  var os = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function (body) {
    try { if (this.__sqGraph) this.__sqOp = gqlInfo(body); } catch (e) {}
    return os.apply(this, arguments);
  };
})();
