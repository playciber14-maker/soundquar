import Foundation

/// What a playlist page is opened with: enough to draw its header at once, before the tracks arrive.
struct PlaylistRef: Hashable, Codable {
    enum Kind: String, Codable { case playlist, album, chart, mix }

    let id: String              // numeric id of a user's playlist, or the urn of a SoundCloud-made one
    var isSystem: Bool
    var kind: Kind
    var title: String
    var subtitle: String
    var artworkURL: URL?
    var permalinkURL: URL?
    var trackCount: Int
    var likes: Int

    var kindTitle: String {
        switch kind {
        case .playlist: return "Плейлист"
        case .album: return "Альбом"
        case .chart: return "Чарт"
        case .mix: return "Микс"
        }
    }

    init(_ p: PlaylistItem) {
        id = String(p.id); isSystem = false; kind = p.isAlbum ? .album : .playlist
        title = p.title; subtitle = p.ownerName; artworkURL = p.artworkURL; permalinkURL = p.permalinkURL
        trackCount = p.trackCount; likes = 0
    }

    init(_ p: CatalogPlaylist) {
        id = p.id; isSystem = p.isSystem
        kind = p.isGenreChart ? .chart : p.isSystem ? .mix : p.isAlbum ? .album : .playlist
        title = p.isGenreChart ? "Чарт «\(p.genre ?? p.title)»" : p.title
        subtitle = p.subtitle; artworkURL = p.artworkURL; permalinkURL = p.permalinkURL
        trackCount = p.trackCount; likes = p.likes
    }
}

/// Reading a playlist answer (`/playlists/{id}` or `/system-playlists/{urn}`). The site sends the first
/// few tracks in full and the rest as bare `{id}` stubs; a stub is told by its missing title.
enum PlaylistParse {
    struct Result {
        var ids: [Int] = []
        var full: [Track] = []
        var trackCount: Int?
        var durationMs: Double?
        var likes: Int?
        var title: String?
        var permalinkURL: URL?
    }

    static func parse(_ json: [String: Any]) -> Result {
        var r = Result()
        var seen = Set<Int>()
        for t in json["tracks"] as? [[String: Any]] ?? [] {
            guard let id = (t["id"] as? NSNumber)?.intValue, seen.insert(id).inserted else { continue }
            r.ids.append(id)
            if t["title"] is String, let track = Track(json: t) { r.full.append(track) }
        }
        r.trackCount = (json["track_count"] as? NSNumber)?.intValue
        r.durationMs = (json["duration"] as? NSNumber)?.doubleValue
        r.likes = (json["likes_count"] as? NSNumber)?.intValue
        r.title = json["title"] as? String
        r.permalinkURL = (json["permalink_url"] as? String).flatMap(URL.init(string:))
        return r
    }

    /// The ids still to fetch, in playlist order, at most `limit`.
    static func missing(ids: [Int], loaded: Set<Int>, limit: Int = 50) -> [Int] {
        Array(ids.lazy.filter { !loaded.contains($0) }.prefix(limit))
    }

    /// Search inside the playlist: every word of the query must be in the title or the artist.
    static func filter(_ tracks: [Track], query: String) -> [Track] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return tracks }
        return tracks.filter { t in
            let hay = (t.title + " " + t.artist).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    /// "1 ч 12 мин" / "34 мин".
    static func durationText(_ ms: Double) -> String {
        let min = Int((ms / 60_000).rounded())
        if min >= 60 { return "\(min / 60) ч \(min % 60) мин" }
        return "\(max(min, 1)) мин"
    }
}

/// Walks a playlist answer for playing: first the tracks that came in full, then the bare ids in groups (fetched
/// in order), each group handed over as soon as it is there. Shared by the cards and buttons that start a whole
/// playlist with the app's own player. `onBatch` returns false to stop (the user chose something else meanwhile).
enum PlaylistLoader {
    @MainActor
    static func run(json: [String: Any], batch: Int = 50,
                    fetch: @MainActor ([Int]) async throws -> [Track],
                    onBatch: @MainActor ([Track]) -> Bool) async throws {
        let p = PlaylistParse.parse(json)
        let full = Dictionary(p.full.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let first = p.ids.compactMap { full[$0] }
        if !first.isEmpty, !onBatch(first) { return }
        var pending = p.ids.filter { full[$0] == nil }
        while !pending.isEmpty {
            let chunk = Array(pending.prefix(batch))
            pending.removeFirst(chunk.count)
            let got = try await fetch(chunk)          // deleted or blocked tracks are simply missing from the answer
            if !got.isEmpty, !onBatch(got) { return }
        }
    }
}

/// A track opened "inside" a playlist (`…/track?in=owner/sets/name`): the site then queues the rest of
/// the playlist after it instead of its own related tracks. SoundCloud-made playlists have no such
/// address known to us, so their tracks are opened on their own.
enum PlaylistContext {
    /// The playlist's own page with the track to start from its track list ("#sq-row=/artist/track"):
    /// started from there, the site queues the rest of the playlist after it, in order. nil without a
    /// playlist page or a track address.
    static func rowURL(track: URL?, playlist: URL?) -> URL? {
        guard let track, let playlist, playlist.path.contains("/sets/"), !track.path.isEmpty,
              var c = URLComponents(url: playlist, resolvingAgainstBaseURL: false) else { return nil }
        c.query = nil
        var allowed = CharacterSet.urlFragmentAllowed
        allowed.remove(charactersIn: "#")
        c.percentEncodedFragment = "sq-row=" + (track.path.addingPercentEncoding(withAllowedCharacters: allowed) ?? track.path)
        return c.url
    }

    static func url(track: URL?, playlist: URL?) -> URL? {
        guard let track else { return nil }
        guard let playlist, playlist.path.contains("/sets/"),
              var c = URLComponents(url: track, resolvingAgainstBaseURL: false) else { return track }
        let path = String(playlist.path.drop(while: { $0 == "/" }))
        guard !path.isEmpty else { return track }
        c.queryItems = (c.queryItems ?? []).filter { $0.name != "in" } + [URLQueryItem(name: "in", value: path)]
        return c.url ?? track
    }
}

/// The open playlist page: header, the tracks in order (loaded in batches of 50 after the first answer),
/// and the search inside it. Lists stay in memory for the session, so opening one again is instant.
@MainActor
final class PlaylistModel: ObservableObject {
    enum State: Equatable { case idle, loading, ready, failed(String) }

    @Published private(set) var ref: PlaylistRef?
    @Published private(set) var state: State = .idle
    @Published private(set) var tracks: [Track] = []      // loaded so far, in playlist order
    @Published private(set) var totalCount = 0
    @Published private(set) var durationMs: Double = 0
    @Published private(set) var likes = 0
    @Published var query = ""
    /// Bumped on every open, so the page scrolls back to the top.
    @Published private(set) var openTick = 0

    private let api: SCApi
    private struct Entry { var ids: [Int]; var byId: [Int: Track]; var durationMs: Double?; var likes: Int? }
    private var memory: [String: Entry] = [:]
    private var token = 0

    init(api: SCApi) { self.api = api }

    var shown: [Track] { PlaylistParse.filter(tracks, query: query) }
    var isComplete: Bool { tracks.count >= totalCount }

    func open(_ r: PlaylistRef) {
        token += 1
        let my = token
        ref = r
        query = ""
        openTick += 1
        totalCount = r.trackCount
        likes = r.likes
        durationMs = 0
        if let e = memory[r.id] {
            apply(e)
            state = .ready
            if e.byId.count < e.ids.count { Task { await loadRest(r.id, token: my) } }
            return
        }
        tracks = []
        state = .loading
        Task {
            do {
                let path = SCApi.playlistPath(r)
                guard let json = try await api.get(path) as? [String: Any] else { throw SCApi.ApiError.badResponse }
                guard my == token else { return }
                let p = PlaylistParse.parse(json)
                var e = Entry(ids: p.ids, byId: [:], durationMs: p.durationMs, likes: p.likes)
                for t in p.full { e.byId[t.id] = t }
                memory[r.id] = e
                if let u = p.permalinkURL, ref?.permalinkURL == nil { ref?.permalinkURL = u }
                apply(e)
                state = .ready
                await loadRest(r.id, token: my)
            } catch {
                guard my == token else { return }
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// The remaining tracks, 50 per request, one after another; the list grows as each batch arrives.
    private func loadRest(_ id: String, token my: Int) async {
        while my == token, var e = memory[id] {
            let need = PlaylistParse.missing(ids: e.ids, loaded: Set(e.byId.keys))
            guard !need.isEmpty else { return }
            guard let got = try? await api.tracks(ids: need) else { return }
            for t in got { e.byId[t.id] = t }
            // Deleted or blocked tracks never come back: drop their ids so the loop ends.
            let returned = Set(got.map(\.id))
            let gone = Set(need).subtracting(returned)
            if !gone.isEmpty { e.ids.removeAll { gone.contains($0) } }
            memory[id] = e
            guard my == token else { return }
            apply(e)
        }
    }

    private func apply(_ e: Entry) {
        // Only the loaded prefix in order: a later batch never makes rows jump.
        var list: [Track] = []
        for id in e.ids { guard let t = e.byId[id] else { break }; list.append(t) }
        tracks = list
        totalCount = max(e.ids.count, list.count)
        durationMs = e.durationMs ?? list.reduce(0) { $0 + $1.durationMs }
        if let l = e.likes { likes = l }
    }

    /// The playlist's page with this track to start from its list (see PlaylistContext.rowURL).
    func rowURL(for t: Track) -> URL? {
        PlaylistContext.rowURL(track: t.permalinkURL, playlist: ref?.permalinkURL)
    }

    /// The address to play a track of this playlist with, so the rest of the playlist follows it.
    func playURL(for t: Track) -> URL? {
        guard let ref, !ref.isSystem else { return t.permalinkURL }
        return PlaylistContext.url(track: t.permalinkURL, playlist: ref.permalinkURL)
    }

    // MARK: Previews

    func showForPreview(_ r: PlaylistRef, tracks list: [Track]) {
        ref = r
        tracks = list
        totalCount = list.count
        durationMs = list.reduce(0) { $0 + $1.durationMs }
        likes = r.likes
        state = .ready
    }
}
