// SoundQuar API schema logger. Injected at document start, only while the debug option is on.
// Reports request PATHS (ids scrubbed), parameter NAMES and response KEY NAMES. Never values,
// headers, tokens or cookies.
(function () {
    if (!window.__cumulusDebugApi) return;
    if (!/(^|\.)soundcloud\.com$/.test(location.hostname)) return;   // only the site's own frames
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
      try { window.webkit.messageHandlers.cumulusdebug.postMessage(m); } catch (e) {}
    }
    function isApi(u) { return /(^|\.)soundcloud\.com$/.test(u.hostname) && /^(api|graph)/.test(u.hostname); }
    // GraphQL (graph.soundcloud.com): only the operation name and the NAMES of its variables, never values.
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
    // Request body of a REST call: only the NAMES of its keys and the TYPE of each value, never the values.
    function bodyShape(body) {
      try {
        var b = typeof body === 'string' ? JSON.parse(body) : null;
        if (b === null || typeof b !== 'object') return null;
        if (Array.isArray(b)) b = b[0];
        if (b === null || typeof b !== 'object') return null;
        return shape(b, 2);
      } catch (e) { return null; }
    }
    function report(method, u, status, text, op, reqShape) {
      var m = { method: method, host: u.hostname, path: scrub(u.pathname) + (op ? '#' + op : ''), status: status,
                params: Array.from(u.searchParams.keys()).filter(function (k) { return k !== 'client_id'; }) };
      if (reqShape) m.bodyShape = JSON.stringify(reqShape).slice(0, 600);
      try { m.shape = JSON.stringify(shape(JSON.parse(text), 4)).slice(0, 6000); } catch (e) {}
      send(m);
    }
    // Beacons (navigator.sendBeacon) are fire-and-forget POSTs: log their path and body key names too.
    if (navigator.sendBeacon) {
      var ob = navigator.sendBeacon.bind(navigator);
      navigator.sendBeacon = function (url, data) {
        try {
          var u = new URL(url, location.href);
          if (isApi(u)) report('BEACON', u, 0, '', null, typeof data === 'string' ? bodyShape(data) : { kind: typeof data });
        } catch (e) {}
        return ob(url, data);
      };
    }
    var of = window.fetch;
    window.fetch = function (input, init) {
      var p = of.apply(this, arguments);
      try {
        var url = typeof input === 'string' ? input : (input && input.url) || '';
        var u = new URL(url, location.href);
        if (isApi(u)) {
          var method = (init && init.method) || (input && input.method) || 'GET';
          var op = /^graph/.test(u.hostname) ? gqlInfo(init && init.body) : null;
          var rs = /^api/.test(u.hostname) && !/^get$/i.test(method) ? bodyShape(init && init.body) : null;
          p.then(function (res) { res.clone().text().then(function (t) { report(method, u, res.status, t, op, rs); }); }).catch(function () {});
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
            var t = ''; try { t = this.responseType === '' || this.responseType === 'text' ? this.responseText : ''; } catch (e) {}
            report(method, u, this.status, t, this.__sqOp, /^get$/i.test(method) ? null : this.__sqBody);
          });
        }
      } catch (e) {}
      return oo.apply(this, arguments);
    };
    var os = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.send = function (body) {
      try { if (this.__sqGraph) this.__sqOp = gqlInfo(body); else this.__sqBody = bodyShape(body); } catch (e) {}
      return os.apply(this, arguments);
    };
  })();

