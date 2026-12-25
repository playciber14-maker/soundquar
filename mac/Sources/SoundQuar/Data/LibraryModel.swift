import Foundation
import SwiftUI

/// Everything the Library page shows, computed from the user's likes and play history.
@MainActor
final class LibraryModel: ObservableObject {
    enum State: Equatable { case idle, loading, ready, failed(String) }

    struct MonthStats: Codable, Equatable {
        var plays = 0
        var minutes = 0
        var topArtist: String?
        var spanDays = 0                              // how many days the history really covers (max 30)
        var perDay = Array(repeating: 0, count: 30)   // oldest ... today
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var profile: UserProfile?
    @Published private(set) var fingerprint: GenreFingerprint?
    @Published private(set) var recent: [Track] = []
    @Published private(set) var liked: [Track] = []
    @Published private(set) var month = MonthStats()
    @Published private(set) var ownPlaylists: [PlaylistItem] = []
    @Published private(set) var likedPlaylists: [PlaylistItem] = []
    @Published private(set) var likedAlbums: [PlaylistItem] = []
    @Published private(set) var artists: [Artist] = []
    @Published private(set) var fresh: [Track] = []
    @Published private(set) var freshLoading = false
    @Published private(set) var likedCount = 0
    @Published private(set) var historyCount = 0
    /// Artists played most often (from the play history), for the Home page.
    @Published private(set) var topArtists: [FavoriteArtist] = []
    /// The last plays, newest first (up to 200), for the History page.
    @Published private(set) var history: [HistoryEntry] = []

    /// Background refresh of data that is already shown (from the saved copy or an earlier load).
    @Published private(set) var refreshing = false
    /// When the shown data was loaded; set when it comes from the saved copy or a refresh failed.
    @Published private(set) var shownFrom: Date?
    /// Why the last background refresh failed (the saved data stays on screen).
    @Published private(set) var refreshError: String?

    private let api: SCApi
    private var loading = false
    private(set) var likedPool: [Track] = []
    private var triedDisk = false

    static let cacheName = "library"

    /// Everything the page shows, as saved on disk.
    struct Snapshot: Codable, Equatable {
        var profile: UserProfile
        var fingerprint: GenreFingerprint?
        var recent: [Track]
        var liked: [Track]
        var likedPool: [Track]
        var month: MonthStats
        var ownPlaylists: [PlaylistItem]
        var likedPlaylists: [PlaylistItem]
        var likedAlbums: [PlaylistItem]
        var artists: [Artist]
        var fresh: [Track]
        var likedCount: Int
        var historyCount: Int
        var topArtists: [FavoriteArtist] = []
        var history: [HistoryEntry] = []
    }

    init(api: SCApi) { self.api = api }

    /// First visit: show the saved copy at once (if any) and refresh in the background.
    /// Later visits: nothing to do. A failed first load is retried on the next visit.
    func loadIfNeeded() {
        if !triedDisk {
            triedDisk = true
            let t0 = Date()
            if let env = DiskCache.load(Snapshot.self, name: Self.cacheName) {
                apply(env.value)
                shownFrom = env.savedAt
                state = .ready
                NSLog("[SoundQuar] library shown from saved copy in %.0f ms", Date().timeIntervalSince(t0) * 1000)
                cachedUserId = env.userId
            }
        }
        switch state {
        case .idle, .failed: refresh()
        case .ready where shownFrom != nil && !refreshing && refreshError == nil: refresh()
        default: break
        }
    }

    private var cachedUserId: Int?

    /// A soundcloud.com track address -> the track (for the Home page's "flow" card).
    /// A like or unlike made in the app's own player: the Likes shelf and the count follow at once (the next refresh confirms).
    func noteLike(_ t: Track, on: Bool) {
        let had = likedPool.contains { $0.id == t.id }
        if on, !had {
            likedPool.insert(t, at: 0)
            liked = Array(([t] + liked.filter { $0.id != t.id }).prefix(20))
            likedCount += 1
        } else if !on, had {
            likedPool.removeAll { $0.id == t.id }
            liked.removeAll { $0.id == t.id }
            likedCount = max(0, likedCount - 1)
        }
    }

    /// Playlists made and filled in the app since the last load: the site's list may show them a little later.
    private var noted: [(at: Date, item: PlaylistItem)] = []

    /// A playlist made in the app: first on the shelf at once, with the cover of its first track.
    func noteCreated(_ p: PlaylistItem, first: Track?) {
        var p = p
        if p.artworkURL == nil { p.artworkURL = first?.artworkURL }
        note(p)
        ownPlaylists = [p] + ownPlaylists.filter { $0.id != p.id }
    }

    /// A track was put into an own playlist, which has `count` tracks now.
    func noteAdded(_ t: Track, to id: Int, count: Int) {
        guard let i = ownPlaylists.firstIndex(where: { $0.id == id }) else { return }
        ownPlaylists[i].trackCount = count
        if ownPlaylists[i].artworkURL == nil { ownPlaylists[i].artworkURL = t.artworkURL }
        note(ownPlaylists[i])
    }

    private func note(_ p: PlaylistItem) { noted.removeAll { $0.item.id == p.id }; noted.append((Date(), p)) }

    /// The loaded shelf with what was noted after `start` (a load that began earlier does not know it yet).
    private func withNoted(_ own: [PlaylistItem], since start: Date) -> [PlaylistItem] {
        noted.removeAll { $0.at < start }
        return Self.merge(own, noted.map(\.item))
    }

    static func merge(_ own: [PlaylistItem], _ noted: [PlaylistItem]) -> [PlaylistItem] {
        var out = own
        for p in noted {
            if let i = out.firstIndex(where: { $0.id == p.id }) {
                out[i].trackCount = max(out[i].trackCount, p.trackCount)
                if out[i].artworkURL == nil { out[i].artworkURL = p.artworkURL }
            } else { out.insert(p, at: 0) }
        }
        return out
    }

    func resolve(_ url: URL) async throws -> Track? { try await api.resolveTrack(url) }

    /// A random liked track (the site's autoplay then continues with similar music).
    func randomLikedTrack() -> Track? { likedPool.randomElement() }

    func refresh() {
        guard !loading else { return }
        loading = true
        refreshError = nil
        if state == .ready { refreshing = true } else { state = .loading }
        Task {
            await load()
            loading = false
            refreshing = false
        }
    }

    /// Preview renders: show made-up data and never touch the network or the saved copy.
    func showPreview(_ s: Snapshot) { triedDisk = true; apply(s); state = .ready }

    private func apply(_ s: Snapshot) {
        profile = s.profile
        fingerprint = s.fingerprint
        recent = s.recent
        liked = s.liked
        likedPool = s.likedPool
        month = s.month
        ownPlaylists = s.ownPlaylists
        likedPlaylists = s.likedPlaylists
        likedAlbums = s.likedAlbums
        artists = s.artists
        fresh = s.fresh
        likedCount = s.likedCount
        historyCount = s.historyCount
        topArtists = s.topArtists
        history = s.history
    }

    private func load() async {
        let t0 = Date()
        do {
            let me = try await api.me()
            // Saved data of another account must not stay on screen.
            if let other = cachedUserId, other != me.id {
                cachedUserId = nil
                DiskCache.clear()
                apply(Snapshot(profile: me, fingerprint: nil, recent: [], liked: [], likedPool: [], month: MonthStats(),
                               ownPlaylists: [], likedPlaylists: [], likedAlbums: [], artists: [], fresh: [],
                               likedCount: 0, historyCount: 0))
                shownFrom = nil
                state = .loading
                refreshing = false
            }
            let likes = try await api.likedTracks(maxItems: 500)
            let history = try await api.playHistory(maxItems: 500)

            // Everything is built aside and shown at once, so data already on screen does not flicker.
            var snap = Snapshot(profile: me, fingerprint: nil, recent: [], liked: [], likedPool: [], month: MonthStats(),
                                ownPlaylists: [], likedPlaylists: [], likedAlbums: [], artists: [], fresh: [],
                                likedCount: likes.count, historyCount: history.count)
            snap.liked = Array(likes.map(\.track).prefix(20))
            snap.likedPool = likes.map(\.track)

            // Each play counts, so what you replay weighs more; likes add what you chose to keep.
            // Tracks without a genre are left out of the percentages (user's decision), but still counted in the caption.
            snap.fingerprint = GenreStats.fingerprint(tracks: likes.map(\.track) + history.map(\.track), includeUnspecified: false)

            let newestFirst = history.sorted { $0.playedAt > $1.playedAt }
            var seen = Set<Int>()
            snap.recent = newestFirst.compactMap { seen.insert($0.track.id).inserted ? $0.track : nil }.prefix(14).map { $0 }
            snap.month = Self.monthStats(from: history)
            snap.topArtists = FavoriteArtist.top(from: history.map(\.track), limit: 8)
            snap.history = Array(newestFirst.prefix(200))

            // Secondary shelves: if one of them fails the page still shows likes and history
            // (a failed one keeps what is already on screen).
            if let items = try? await api.libraryPlaylists() {
                let shelves = Self.shelves(from: items, meId: me.id)
                let covers = await missingCovers(shelves.own + shelves.likedPlaylists + shelves.albums)
                func withCovers(_ list: [PlaylistItem]) -> [PlaylistItem] {
                    list.map { var p = $0; if p.artworkURL == nil, let u = covers[p.id] { p.artworkURL = u }; return p }
                }
                snap.ownPlaylists = withNoted(withCovers(shelves.own), since: t0)
                snap.likedPlaylists = withCovers(shelves.likedPlaylists)
                snap.likedAlbums = withCovers(shelves.albums)
            } else {
                snap.ownPlaylists = ownPlaylists; snap.likedPlaylists = likedPlaylists; snap.likedAlbums = likedAlbums
            }
            snap.artists = (try? await api.followings()) ?? artists
            snap.fresh = fresh                                  // replaced below once the new feed is ready
            apply(snap)
            state = .ready
            shownFrom = nil

            snap.fresh = await loadFresh(artists: snap.artists)
            fresh = snap.fresh
            cachedUserId = me.id
            DiskCache.save(snap, name: Self.cacheName, userId: me.id)
            NSLog("[SoundQuar] library loaded in %.0f ms", Date().timeIntervalSince(t0) * 1000)
        } catch {
            if state == .ready {
                refreshError = error.localizedDescription       // keep the saved data on screen
                if shownFrom == nil { shownFrom = Date() }
            } else {
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// Playlists without their own artwork get the cover of their first track that has one.
    /// At most 30 requests, 4 at a time; a failed one just keeps the placeholder.
    private func missingCovers(_ items: [PlaylistItem]) async -> [Int: URL] {
        let ids = PlaylistCover.needing(items, cap: 30)
        var covers: [Int: URL] = [:]
        guard !ids.isEmpty else { return covers }
        // Covers found earlier are reused, so a refresh does not ask again.
        let known = Dictionary((ownPlaylists + likedPlaylists + likedAlbums).compactMap { p in p.artworkURL.map { (p.id, $0) } },
                               uniquingKeysWith: { a, _ in a })
        let toAsk = ids.filter { known[$0] == nil }
        for id in ids { if let u = known[id] { covers[id] = u } }
        var next = 0
        await withTaskGroup(of: (Int, URL?).self) { group in
            func add() {
                guard next < toAsk.count else { return }
                let id = toAsk[next]; next += 1
                group.addTask { @MainActor [api] in (id, try? await api.playlistCover(id)) }
            }
            for _ in 0..<4 { add() }
            for await (id, url) in group { if let url { covers[id] = url }; add() }
        }
        return covers
    }

    /// "Свежее от подписок": newest own tracks of followed artists (no reposts). Never fails the page.
    private func loadFresh(artists: [Artist]) async -> [Track] {
        guard !artists.isEmpty else { return [] }
        freshLoading = true
        defer { freshLoading = false }
        let shortcuts = (try? await api.artistShortcutIds()) ?? []
        let ids = FreshFeed.artistOrder(shortcuts: shortcuts, followings: artists.map(\.id), cap: FreshFeed.maxArtists)
        var all: [Track] = []
        var next = 0
        await withTaskGroup(of: [Track].self) { group in
            func add() {
                guard next < ids.count else { return }
                let id = ids[next]; next += 1
                group.addTask { @MainActor [api] in (try? await api.userTracks(id, limit: 5)) ?? [] }
            }
            for _ in 0..<FreshFeed.parallel { add() }       // at most 4 requests at a time
            for await tracks in group { all += tracks; add() }
        }
        return FreshFeed.build(all, now: Date())
    }

    /// Forget the saved copy (Settings). What is on screen stays until the next refresh.
    func forgetSaved() { DiskCache.clear(); cachedUserId = nil }

    struct Shelves {
        var own: [PlaylistItem] = []
        var likedPlaylists: [PlaylistItem] = []
        var albums: [PlaylistItem] = []
    }

    /// Albums (yours or liked) go together; other playlists split by who owns them.
    nonisolated static func shelves(from items: [PlaylistItem], meId: Int) -> Shelves {
        var s = Shelves()
        for item in items {
            if item.isAlbum { s.albums.append(item) }
            else if item.ownerId == meId { s.own.append(item) }
            else { s.likedPlaylists.append(item) }
        }
        return s
    }

    nonisolated static func monthStats(from history: [HistoryEntry], now: Date = Date()) -> MonthStats {
        var stats = MonthStats()
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        var artists: [String: Int] = [:]
        var ms = 0.0
        var oldest: Date?
        for e in history where e.playedAt >= cutoff && e.playedAt <= now.addingTimeInterval(3600) {
            stats.plays += 1
            if oldest == nil || e.playedAt < oldest! { oldest = e.playedAt }
            ms += e.track.durationMs
            if !e.track.artist.isEmpty { artists[e.track.artist, default: 0] += 1 }
            let daysAgo = Int(now.timeIntervalSince(e.playedAt) / 86_400)
            let idx = 29 - min(max(daysAgo, 0), 29)
            stats.perDay[idx] += 1
        }
        if let oldest { stats.spanDays = min(30, max(1, Int((now.timeIntervalSince(oldest) / 86_400).rounded(.up)))) }
        stats.minutes = Int((ms / 60_000).rounded())
        stats.topArtist = artists.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.first?.key
        return stats
    }
}

/// Pure helpers for "Свежее от подписок", kept separate so the self-test can check them.
enum FreshFeed {
    static let maxArtists = 60
    static let parallel = 4
    static let windowDays = 60.0
    static let maxTracks = 20

    /// Artists with unread updates first (the site's order), then the rest of the followings; no repeats.
    static func artistOrder(shortcuts: [Int], followings: [Int], cap: Int) -> [Int] {
        var seen = Set<Int>(), out: [Int] = []
        for id in shortcuts + followings where seen.insert(id).inserted {
            out.append(id)
            if out.count == cap { break }
        }
        return out
    }

    /// Tracks of the last 60 days, newest first, each track once, at most 20.
    static func build(_ tracks: [Track], now: Date) -> [Track] {
        let cutoff = now.addingTimeInterval(-windowDays * 86_400)
        var seen = Set<Int>()
        return tracks
            .compactMap { t -> (Track, Date)? in
                guard let d = t.releaseDate(now: now), d >= cutoff, t.permalinkURL != nil else { return nil }
                return (t, d)
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id > $1.0.id }
            .compactMap { seen.insert($0.0.id).inserted ? $0.0 : nil }
            .prefix(maxTracks).map { $0 }
    }

    /// "now", "5h", "3d", "2w", "1mo" — like the reference app.
    static func age(_ date: Date?, now: Date) -> String {
        guard let date else { return "" }
        let s = max(0, now.timeIntervalSince(date))
        let h = Int(s / 3600), d = Int(s / 86_400)
        if h < 1 { return "now" }
        if d < 1 { return "\(h)h" }
        if d < 7 { return "\(d)d" }
        if d < 30 { return "\(d / 7)w" }
        return "\(d / 30)mo"
    }
}

/// An artist the user plays often, counted from the play history.
struct FavoriteArtist: Codable, Equatable, Identifiable {
    let id: Int
    var name: String
    var avatarURL: URL?
    var plays: Int

    /// Most played artists first (ties: name); tracks without an artist id are skipped.
    static func top(from tracks: [Track], limit: Int) -> [FavoriteArtist] {
        var byId: [Int: FavoriteArtist] = [:]
        for t in tracks where t.artistId != 0 {
            if var a = byId[t.artistId] { a.plays += 1; if a.avatarURL == nil { a.avatarURL = t.artistAvatarURL }; byId[t.artistId] = a }
            else { byId[t.artistId] = FavoriteArtist(id: t.artistId, name: t.artist, avatarURL: t.artistAvatarURL, plays: 1) }
        }
        return byId.values.sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.name.lowercased() < $1.name.lowercased() }
            .prefix(limit).map { $0 }
    }
}
