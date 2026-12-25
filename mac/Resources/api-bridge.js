// SoundQuar API bridge. Injected at document start on soundcloud.com.
//
// It learns the authorisation that the SITE ITSELF uses for its own api-v2 calls
// (the Authorization header and the public client_id) and keeps it ONLY in this page's
// memory: nothing is written to disk, logged, or sent anywhere except back to
// api-v2.soundcloud.com. window.__sqApi() then lets the app read the user's own data
// (likes, history, ...) with that same session.
(function () {
  if (window.__sqApiInstalled) return;
  window.__sqApiInstalled = true;

  var API_HOST = 'api-v2.soundcloud.com';
  var auth = { headers: {}, clientId: null, appVersion: null, appLocale: null };
  var originalFetch = window.fetch;

  function parse(u) { try { return new URL(u, location.href); } catch (e) { return null; } }
  function isApi(u) { var p = parse(u); return !!p && p.hostname === API_HOST; }

  function learnUrl(u) {
    var p = parse(u);
    if (!p || p.hostname !== API_HOST) return;
    var c = p.searchParams.get('client_id'); if (c) auth.clientId = c;
    var v = p.searchParams.get('app_version'); if (v) auth.appVersion = v;
    var l = p.searchParams.get('app_locale'); if (l) auth.appLocale = l;
  }
  function learnHeader(name, value) {
    if (/^authorization$/i.test(String(name)) && value) auth.headers['Authorization'] = String(value);
  }
  function learnHeaders(h) {
    if (!h) return;
    if (Array.isArray(h)) { h.forEach(function (p) { learnHeader(p[0], p[1]); }); }
    else if (typeof h.forEach === 'function') { h.forEach(function (v, k) { learnHeader(k, v); }); }
    else { Object.keys(h).forEach(function (k) { learnHeader(k, h[k]); }); }
  }

  window.fetch = function (input, init) {
    try {
      var url = typeof input === 'string' ? input : (input && input.url) || '';
      if (isApi(url)) {
        learnUrl(url);
        learnHeaders((init && init.headers) || (input && input.headers));
      }
    } catch (e) {}
    return originalFetch.apply(this, arguments);
  };

  var xhrOpen = XMLHttpRequest.prototype.open;
  var xhrSetHeader = XMLHttpRequest.prototype.setRequestHeader;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__sqUrl = url;
    try { if (isApi(url)) learnUrl(url); } catch (e) {}
    return xhrOpen.apply(this, arguments);
  };
  XMLHttpRequest.prototype.setRequestHeader = function (k, v) {
    try { if (this.__sqUrl && isApi(this.__sqUrl)) learnHeader(k, v); } catch (e) {}
    return xhrSetHeader.apply(this, arguments);
  };

  function err(code) { return JSON.stringify({ __sqError: code }); }

  // Reads one api-v2 URL (absolute, or a path) with the learned session. Returns JSON text.
  window.__sqApi = async function (target) {
    var url = parse(target);
    if (!url || url.hostname !== API_HOST) {
      // a bare path like "/me" is resolved against the API host
      try { url = new URL(String(target), 'https://' + API_HOST); } catch (e) { return err('bad_url'); }
    }
    if (url.hostname !== API_HOST) return err('host_not_allowed');
    if (!auth.clientId && !auth.headers.Authorization) return err('no_auth');
    if (auth.clientId && !url.searchParams.has('client_id')) url.searchParams.set('client_id', auth.clientId);
    if (auth.appVersion && !url.searchParams.has('app_version')) url.searchParams.set('app_version', auth.appVersion);
    if (auth.appLocale && !url.searchParams.has('app_locale')) url.searchParams.set('app_locale', auth.appLocale);

    var res;
    try {
      res = await originalFetch.call(window, url.toString(), { headers: auth.headers, credentials: 'include' });
    } catch (e1) {
      try { res = await originalFetch.call(window, url.toString(), { headers: auth.headers, credentials: 'omit' }); }
      catch (e2) { return err('network'); }
    }
    if (!res.ok) return err('http_' + res.status);
    return await res.text();
  };

  // The first write the app makes: tells SoundCloud a track was played, exactly like the site's own player does
  // when a track starts (POST /me/play-history with {"track_urn": "soundcloud:tracks:<id>"}). It takes only a
  // track number, nothing else can be sent, and the session never leaves the page.
  window.__sqRecordPlay = async function (id) {
    id = Number(id);
    if (!Number.isSafeInteger(id) || id <= 0) return err('bad_id');
    if (!auth.clientId && !auth.headers.Authorization) return err('no_auth');
    var url = new URL('/me/play-history', 'https://' + API_HOST);
    if (auth.appVersion) url.searchParams.set('app_version', auth.appVersion);
    if (auth.appLocale) url.searchParams.set('app_locale', auth.appLocale);
    var headers = {};
    Object.keys(auth.headers).forEach(function (k) { headers[k] = auth.headers[k]; });
    headers['Content-Type'] = 'application/json';
    var res;
    try {
      res = await originalFetch.call(window, url.toString(),
        { method: 'POST', headers: headers, credentials: 'include', body: JSON.stringify({ track_urn: 'soundcloud:tracks:' + id }) });
    } catch (e) { return err('network'); }
    return res.ok ? 'ok' : err('http_' + res.status);
  };

  // The SECOND write: like / unlike a track, exactly like the site's own like button
  // (PUT or DELETE /users/<my id>/track_likes/<track id>, no body; paths checked on 2026-12-04). It takes only two numbers
  // and a boolean; nothing else can be sent, and the session never leaves the page.
  window.__sqLike = async function (userId, trackId, on) {
    userId = Number(userId); trackId = Number(trackId);
    if (!Number.isSafeInteger(userId) || userId <= 0 || !Number.isSafeInteger(trackId) || trackId <= 0) return err('bad_id');
    if (!auth.clientId && !auth.headers.Authorization) return err('no_auth');
    var url = new URL('/users/' + userId + '/track_likes/' + trackId, 'https://' + API_HOST);
    if (auth.appVersion) url.searchParams.set('app_version', auth.appVersion);
    if (auth.appLocale) url.searchParams.set('app_locale', auth.appLocale);
    var res;
    try {
      res = await originalFetch.call(window, url.toString(),
        { method: on === true ? 'PUT' : 'DELETE', headers: auth.headers, credentials: 'include' });
    } catch (e) { return err('network'); }
    return res.ok ? 'ok' : err('http_' + res.status);
  };

  // The THIRD kind of write: the user's own playlists, exactly like the site's own "Add to playlist" window (its public code,
  // 2026-12-25). A new one is POST /playlists; the tracks of one are PUT /playlists/<id> with the WHOLE list of track numbers
  // (the site has no "add one"). Only a title, public or private, and up to 500 track numbers can be sent.
  function trackNumbers(list) {
    if (!Array.isArray(list) || list.length > 500) return null;
    var out = list.map(Number), seen = {};
    for (var i = 0; i < out.length; i++) {
      if (!Number.isSafeInteger(out[i]) || out[i] <= 0 || seen[out[i]]) return null;
      seen[out[i]] = true;
    }
    return out;
  }
  async function savePlaylist(method, path, playlist) {
    if (!auth.clientId && !auth.headers.Authorization) return err('no_auth');
    var url = new URL(path, 'https://' + API_HOST);
    if (auth.appVersion) url.searchParams.set('app_version', auth.appVersion);
    if (auth.appLocale) url.searchParams.set('app_locale', auth.appLocale);
    var headers = {};
    Object.keys(auth.headers).forEach(function (k) { headers[k] = auth.headers[k]; });
    headers['Content-Type'] = 'application/json';
    var res;
    try {
      res = await originalFetch.call(window, url.toString(),
        { method: method, headers: headers, credentials: 'include', body: JSON.stringify({ playlist: playlist }) });
    } catch (e) { return err('network'); }
    if (!res.ok) return err('http_' + res.status);
    try { return await res.text() || '{}'; } catch (e) { return '{}'; }
  }
  window.__sqNewPlaylist = async function (title, isPrivate, trackIds) {
    title = String(title == null ? '' : title).trim();
    var ids = trackNumbers(trackIds);
    if (!title || title.length > 255) return err('bad_title');
    if (!ids) return err('bad_id');
    return await savePlaylist('POST', '/playlists', { title: title, sharing: isPrivate === false ? 'public' : 'private', tracks: ids });
  };
  window.__sqSetPlaylistTracks = async function (playlistId, trackIds) {
    playlistId = Number(playlistId);
    var ids = trackNumbers(trackIds);
    if (!Number.isSafeInteger(playlistId) || playlistId <= 0 || !ids || !ids.length) return err('bad_id');
    return await savePlaylist('PUT', '/playlists/' + playlistId, { tracks: ids });
  };

  // Only booleans, never the values themselves.
  window.__sqAuthState = function () {
    return JSON.stringify({ clientId: !!auth.clientId, authHeader: !!auth.headers.Authorization });
  };
})();
