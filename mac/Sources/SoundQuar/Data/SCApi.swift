import Foundation
import WebKit

/// Reads the user's own SoundCloud data through the logged-in web view.
/// The authorisation is learned by api-bridge.js from the site's own requests and never
/// leaves the page; this class only sends paths in and receives JSON out.
@MainActor
final class SCApi {
    enum ApiError: LocalizedError {
        case webViewMissing, notReady, http(String), badResponse, timedOut

        /// No answer came, so a change may have been made all the same.
        var unsure: Bool {
            switch self { case .timedOut, .badResponse: return true; case .http(let c): return c == "network"; default: return false }
        }

        var errorDescription: String? {
            switch self {
            case .webViewMissing: return "Окно ещё не готово."
            case .notReady: return "Войдите в SoundCloud и откройте любую страницу сайта, затем повторите."
            case .http(let code): return "SoundCloud ответил ошибкой (\(code))."
            case .badResponse: return "Ответ SoundCloud в неожиданном формате."
            case .timedOut: return "SoundCloud не ответил вовремя. Нажмите «Обновить»."
            }
        }
    }

    private weak var webView: WKWebView?
    private var cachedProfile: UserProfile?

    func attach(to webView: WKWebView) { self.webView = webView }

    /// api-bridge.js at document start, so the site's very first calls are seen.
    static func makeScript() -> WKUserScript? {
        guard let src = AppResources.string("api-bridge.js") else { return nil }
        return WKUserScript(source: src, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    // MARK: Low level

    /// GET one api-v2 URL or path. Returns the parsed JSON.
    func get(_ target: String) async throws -> Any {
        guard let webView else { throw ApiError.webViewMissing }
        // At launch the pages ask for data while the site is still loading under them. A call sent into
        // a page that is being replaced never answers, so: wait until the site has finished loading,
        // give every call a time limit, and retry (the session may also not be known yet).
        for attempt in 0..<16 {
            await waitForPage(webView)
            do { return try await withLimit(seconds: 20) { try await self.getOnce(target, webView) } }
            catch ApiError.notReady where attempt < 15 { try? await Task.sleep(nanoseconds: 500_000_000) }
            catch ApiError.timedOut where attempt < 2 { continue }
        }
        throw ApiError.notReady
    }

    /// Waits (up to ~20 s) until the site's page has finished loading.
    private func waitForPage(_ webView: WKWebView) async {
        for _ in 0..<80 {
            if !webView.isLoading, webView.url?.host?.hasSuffix("soundcloud.com") == true { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    private func withLimit<T>(seconds: Double, _ body: @escaping @MainActor () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { @MainActor in try await body() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw ApiError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw ApiError.timedOut }
            return first
        }
    }

    private func getOnce(_ target: String, _ webView: WKWebView) async throws -> Any {
        let result = try await webView.callAsyncJavaScript(
            "return await window.__sqApi(target);",
            arguments: ["target": target], in: nil, contentWorld: .page)
        guard let text = result as? String, let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else { throw ApiError.badResponse }
        if let dict = json as? [String: Any], let code = dict["__sqError"] as? String {
            throw code == "no_auth" ? ApiError.notReady : ApiError.http(code)
        }
        return json
    }

    /// Tells SoundCloud that track `id` was played (the site's own player does this when a track starts), so the
    /// listening history and "continue listening" stay right while the app plays by itself. Failures are only logged.
    func reportPlay(trackId id: Int) async {
        guard let webView else { return }
        let result = try? await webView.callAsyncJavaScript(
            "return window.__sqRecordPlay ? await window.__sqRecordPlay(id) : 'no_bridge';",
            arguments: ["id": id], in: nil, contentWorld: .page)
        if (result as? String) != "ok" { NSLog("[SoundQuar] play report failed: %@", String((result as? String) ?? "no_result").prefix(80) as CVarArg) }
    }

    /// Follows `next_href` pages and returns up to `maxItems` raw items of `collection`.
    func collect(_ path: String, pageSize: Int = 50, maxItems: Int = 500) async throws -> [[String: Any]] {
        var items: [[String: Any]] = []
        let sep = path.contains("?") ? "&" : "?"
        var next: String? = "\(path)\(sep)limit=\(pageSize)&linked_partitioning=1"
        var guardPages = 0
        while let url = next, items.count < maxItems, guardPages < 60 {
            guardPages += 1
            guard let page = try await get(url) as? [String: Any] else { throw ApiError.badResponse }
            if let c = page["collection"] as? [[String: Any]] { items += c }
            next = page["next_href"] as? String       // absolute api-v2 URL, or null at the end
        }
        return Array(items.prefix(maxItems))
    }

    // MARK: Typed helpers

    func me() async throws -> UserProfile {
        if let p = cachedProfile { return p }
        guard let json = try await get("/me") as? [String: Any],
              let id = (json["id"] as? NSNumber)?.intValue else { throw ApiError.badResponse }
        let name = (json["username"] as? String) ?? (json["full_name"] as? String) ?? ""
        let p = UserProfile(id: id, username: name, avatarURL: (json["avatar_url"] as? String).flatMap(URL.init(string:)))
        cachedProfile = p
        return p
    }

    func myUserId() async throws -> Int { try await me().id }

    func likedTracks(maxItems: Int = 500) async throws -> [LikedTrack] {
        let id = try await myUserId()
        let raw = try await collect("/users/\(id)/track_likes", maxItems: maxItems)
        return raw.compactMap { item in
            guard let t = (item["track"] as? [String: Any]).flatMap(Track.init(json:)) else { return nil }
            return LikedTrack(track: t, likedAt: SCDate.parse(item["created_at"] as? String))
        }
    }

    /// The ids of every liked track, following `next_href` until an empty page (one page held all 92 in step N0).
    func likedTrackIds() async throws -> Set<Int> {
        var ids = Set<Int>()
        var next: String? = "/me/track_likes/ids?limit=5000&linked_partitioning=1"
        var pages = 0
        while let url = next, pages < 40 {
            pages += 1
            guard let page = try await get(url) as? [String: Any] else { throw ApiError.badResponse }
            let (got, more) = Self.parseLikedIds(page)
            ids.formUnion(got)
            next = got.isEmpty ? nil : more
        }
        return ids
    }

    /// A page of `/me/track_likes/ids`: `{collection: [number], next_href}`.
    nonisolated static func parseLikedIds(_ page: [String: Any]) -> (ids: [Int], next: String?) {
        ((page["collection"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }, page["next_href"] as? String)
    }

    /// Likes (`on`) or unlikes a track of the user's own account: `PUT` / `DELETE /users/{me}/track_likes/{id}`, sent by the page
    /// (api-bridge.js `__sqLike`, which accepts only numbers). Throws when the site refuses.
    func setLike(trackId: Int, on: Bool) async throws {
        guard let webView else { throw ApiError.webViewMissing }
        let me = try await myUserId()
        let result = try await webView.callAsyncJavaScript(
            "return window.__sqLike ? await window.__sqLike(userId, id, on) : 'no_bridge';",
            arguments: ["userId": me, "id": trackId, "on": on], in: nil, contentWorld: .page)
        try Self.checkLikeResult(result as? String)
    }

    /// "ok" is success; anything else is the bridge's error JSON (`{"__sqError": "http_403"}`) or a bare word.
    nonisolated static func checkLikeResult(_ text: String?) throws {
        guard let text else { throw ApiError.badResponse }
        if text == "ok" { return }
        if let data = text.data(using: .utf8), let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let code = d["__sqError"] as? String { throw code == "no_auth" ? ApiError.notReady : ApiError.http(code) }
        throw ApiError.http(String(text.prefix(40)))
    }

    /// One writing call of the page's bridge (`window.` + `expression`) with a time limit; its answer is JSON. An error of the
    /// bridge (`{"__sqError": ...}`) is thrown.
    func call(_ expression: String, _ arguments: [String: Any]) async throws -> Any {
        guard let webView else { throw ApiError.webViewMissing }
        return try await withLimit(seconds: 25) {
            let result = try await webView.callAsyncJavaScript("return await window.\(expression);", arguments: arguments, in: nil, contentWorld: .page)
            guard let text = result as? String, let data = text.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { throw ApiError.badResponse }
            if let code = (json as? [String: Any])?["__sqError"] as? String { throw code == "no_auth" ? ApiError.notReady : ApiError.http(code) }
            return json
        }
    }

    func playHistory(maxItems: Int = 500) async throws -> [HistoryEntry] {
        let raw = try await collect("/me/play-history/tracks", maxItems: maxItems)
        return raw.compactMap { item in
            guard let t = (item["track"] as? [String: Any]).flatMap(Track.init(json:)) else { return nil }
            let ms = (item["played_at"] as? NSNumber)?.doubleValue ?? 0
            return HistoryEntry(track: t, playedAt: Date(timeIntervalSince1970: ms / 1000))
        }
    }

    func libraryPlaylists(maxItems: Int = 300) async throws -> [PlaylistItem] {
        let raw = try await collect("/me/library/all", maxItems: maxItems)
        var seen = Set<Int>()
        return raw.compactMap(PlaylistItem.init(libraryItem:)).filter { seen.insert($0.id).inserted }
    }

    /// The Discover page's selections (shelves of playlists and the genre charts).
    func mixedSelections() async throws -> CatalogParse.Result {
        CatalogParse.mixedSelections(try await collect("/mixed-selections", pageSize: 10, maxItems: 40))
    }

    /// Full track objects for bare ids, in the order of `ids` (the site answers up to 50 per call).
    func tracks(ids: [Int]) async throws -> [Track] {
        var byId: [Int: Track] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 50).map({ Array(ids[$0..<min($0 + 50, ids.count)]) }) {
            let list = chunk.map(String.init).joined(separator: "%2C")
            let raw = try await get("/tracks?ids=\(list)")
            for t in (raw as? [[String: Any]] ?? []).compactMap(Track.init(json:)) { byId[t.id] = t }
        }
        return ids.compactMap { byId[$0] }
    }

    /// The api-v2 path of a playlist: a user's playlist or album by its number, a SoundCloud-made one (mix, chart) by its urn.
    nonisolated static func playlistPath(_ r: PlaylistRef) -> String {
        r.isSystem
            ? "/system-playlists/" + (r.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? r.id)
            : "/playlists/\(r.id)"
    }

    /// The tracks of a whole playlist, handed over in batches as they arrive (see PlaylistLoader). Throws when the playlist
    /// itself or a later batch cannot be read; what was handed over before stays valid.
    func playlistTracks(_ ref: PlaylistRef, onBatch: @MainActor ([Track]) -> Bool) async throws {
        guard let json = try await get(Self.playlistPath(ref)) as? [String: Any] else { throw ApiError.badResponse }
        try await PlaylistLoader.run(json: json, fetch: { try await self.tracks(ids: $0) }, onBatch: onBatch)
    }

    /// What the site plays after a track when nothing else is queued: `GET /tracks/{id}/related` (full tracks, about 45;
    /// the site sends `user_id` too, it also works without). Checked in step N0 (2026-12-04).
    func relatedTracks(id: Int, limit: Int = 50) async throws -> [Track] {
        var path = "/tracks/\(id)/related?limit=\(limit)&linked_partitioning=1&offset=0"
        if let me = try? await myUserId() { path += "&user_id=\(me)" }
        return Self.parseRelated(try await get(path))
    }

    /// The tracks of a `related` answer (`{collection: [track, ...]}`); an item without id or title (a bare stub) is skipped.
    nonisolated static func parseRelated(_ raw: Any?) -> [Track] {
        ((raw as? [String: Any])?["collection"] as? [[String: Any]] ?? []).compactMap(Track.init(json:)).filter { !$0.title.isEmpty }
    }

    enum SearchKind: String, CaseIterable { case tracks, playlists, albums, users }

    /// One page of the site's search for one kind of result.
    func search(_ query: String, kind: SearchKind, limit: Int = 30) async throws -> [[String: Any]] {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        let q = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        guard let page = try await get("/search/\(kind.rawValue)?q=\(q)&limit=\(limit)&offset=0&linked_partitioning=1")
                as? [String: Any] else { throw ApiError.badResponse }
        return page["collection"] as? [[String: Any]] ?? []
    }

    /// A cover for a playlist that has none of its own: the first of its tracks that has artwork
    /// (the site returns the first few tracks of a playlist in full).
    func playlistCover(_ id: Int) async throws -> URL? {
        guard let p = try await get("/playlists/\(id)") as? [String: Any] else { throw ApiError.badResponse }
        return PlaylistCover.pick(p["tracks"] as? [[String: Any]] ?? [])
    }

    /// What a soundcloud.com page address is: the raw answer of `/resolve` (a track, a playlist, a user...).
    func resolve(_ url: URL) async throws -> Any {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/:")
        let q = url.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        return try await get("/resolve?url=\(q)")
    }

    /// A soundcloud.com page address -> its track (used for the track that is playing right now).
    func resolveTrack(_ url: URL) async throws -> Track? {
        guard let json = try await resolve(url) as? [String: Any], (json["kind"] as? String) == "track" else { return nil }
        return Track(json: json)
    }

    /// A SoundCloud-made playlist (mix) with its tracks; the first few come in full, the rest as ids.
    func systemPlaylist(_ urn: String) async throws -> CatalogPlaylist? {
        let enc = urn.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? urn
        guard let json = try await get("/system-playlists/\(enc)") as? [String: Any] else { return nil }
        return CatalogPlaylist(json: json)
    }

    /// An artist's newest own tracks (the site returns them newest first).
    func userTracks(_ userId: Int, limit: Int = 5) async throws -> [Track] {
        guard let page = try await get("/users/\(userId)/tracks?limit=\(limit)&offset=0&linked_partitioning=1")
                as? [String: Any] else { throw ApiError.badResponse }
        return (page["collection"] as? [[String: Any]] ?? []).compactMap(Track.init(json:))
    }

    /// Ids of followed artists the site marks as having unread updates, most recent first.
    func artistShortcutIds() async throws -> [Int] {
        let raw = try await collect("/me/artist-shortcuts", pageSize: 50, maxItems: 100)
        return raw.compactMap { (($0["user"] as? [String: Any])?["id"] as? NSNumber)?.intValue }
    }

    func followings(maxItems: Int = 300) async throws -> [Artist] {
        let id = try await myUserId()
        let raw = try await collect("/users/\(id)/followings", maxItems: maxItems)
        return raw.compactMap(Artist.init(json:))
    }
}
