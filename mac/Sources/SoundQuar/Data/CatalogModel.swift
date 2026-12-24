import Foundation
import SwiftUI

/// Everything the Catalog page shows. All of it comes from SoundCloud's own Discover data
/// (`/mixed-selections`), its genre charts and its search; nothing is made up.
@MainActor
final class CatalogModel: ObservableObject {
    enum State: Equatable { case idle, loading, ready, failed(String) }

    /// "From your taste": one of the user's top genres and the chart the site has for it.
    struct TasteRow: Identifiable, Equatable, Codable {
        let genre: GenreShare
        let chart: CatalogPlaylist
        let related: Bool            // the site has no chart for this genre; `chart` is the nearest one
        var tracks: [Track]
        var id: String { genre.name }
    }

    enum SearchFilter: String, CaseIterable, Identifiable {
        case tracks = "Треки", playlists = "Плейлисты", albums = "Альбомы", users = "Артисты"
        var id: String { rawValue }
        var kind: SCApi.SearchKind {
            switch self { case .tracks: .tracks; case .playlists: .playlists; case .albums: .albums; case .users: .users }
        }
    }

    enum SearchResults: Equatable {
        case none, loading, tracks([Track]), playlists([CatalogPlaylist]), users([Artist]), failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var sections: [CatalogSection] = []
    @Published private(set) var charts: [CatalogPlaylist] = []
    @Published private(set) var showcase: CatalogPlaylist?
    @Published private(set) var taste: [TasteRow] = []
    @Published private(set) var skippedGenres: [String] = []     // user genres the site has no chart for
    @Published private(set) var openChart: CatalogPlaylist?
    @Published private(set) var openChartTracks: [Track] = []
    @Published private(set) var openChartLoading = false
    @Published private(set) var results: SearchResults = .none

    @Published private(set) var refreshing = false
    @Published private(set) var shownFrom: Date?
    @Published private(set) var refreshError: String?

    private let api: SCApi
    private var loading = false
    private var triedDisk = false

    static let cacheName = "catalog"

    struct Snapshot: Codable, Equatable {
        var sections: [CatalogSection]
        var charts: [CatalogPlaylist]
        var showcase: CatalogPlaylist?
        var taste: [TasteRow]
        var skippedGenres: [String]
    }

    private var snapshot: Snapshot {
        Snapshot(sections: sections, charts: charts, showcase: showcase, taste: taste, skippedGenres: skippedGenres)
    }

    private func save() {
        guard state == .ready, !sections.isEmpty || !charts.isEmpty else { return }
        DiskCache.save(snapshot, name: Self.cacheName, userId: nil)
    }
    private var fingerprint: GenreFingerprint?
    private var trackCache: [Int: Track] = [:]
    private var searchToken = 0

    static let tasteRowSize = 10

    init(api: SCApi) { self.api = api }

    /// Preview renders: show made-up data and never touch the network or the saved copy.
    func showPreview(_ s: Snapshot) {
        triedDisk = true
        sections = s.sections; charts = s.charts; showcase = s.showcase; taste = s.taste; skippedGenres = s.skippedGenres
        state = .ready
    }

    func showPreview(results r: SearchResults) { results = r }

    /// Stage 20: the covers the page shows are fetched and prepared in the background as soon as the data is
    /// there, so a first visit does not load them while the user scrolls (each cover arriving mid-scroll
    /// cost a layout pass: up to 41 frames over 25 ms on real data). The same sizes as the page asks for.
    private func prefetchCovers() {
        guard !AppMode.preview else { return }
        var urls: [URL?] = []
        if let showcase { urls.append(Artwork.sized(showcase.artworkURL)) }
        for row in taste { urls += row.tracks.map { Artwork.sized($0.artworkURL ?? $0.artistAvatarURL) } }
        for s in sections { urls += s.items.map { Artwork.sized($0.artworkURL) } }
        urls += charts.map { Artwork.sized($0.artworkURL, "t200x200") }
        urls += charts.map { Artwork.sized($0.artworkURL) }
        ImageCache.shared.prefetch(urls)
    }

    /// First visit: show the saved copy at once (if any) and refresh in the background.
    func loadIfNeeded() {
        if !triedDisk {
            triedDisk = true
            let t0 = Date()
            if let env = DiskCache.load(Snapshot.self, name: Self.cacheName) {
                let s = env.value
                sections = s.sections; charts = s.charts; showcase = s.showcase
                taste = s.taste; skippedGenres = s.skippedGenres
                for row in s.taste { for t in row.tracks { trackCache[t.id] = t } }   // no need to ask again
                shownFrom = env.savedAt
                state = .ready
                prefetchCovers()
                NSLog("[SoundQuar] catalog shown from saved copy in %.0f ms", Date().timeIntervalSince(t0) * 1000)
            }
        }
        switch state {
        case .idle, .failed: refresh()
        case .ready where shownFrom != nil && !refreshing && refreshError == nil: refresh()
        default: break
        }
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        refreshError = nil
        if state == .ready { refreshing = true } else { state = .loading }
        let t0 = Date()
        Task {
            do {
                let r = try await api.mixedSelections()
                sections = r.sections
                charts = r.charts
                showcase = Self.pickShowcase(r.sections)
                state = .ready
                shownFrom = nil
                await rebuildTaste()
                prefetchCovers()
                save()
                NSLog("[SoundQuar] catalog loaded in %.0f ms", Date().timeIntervalSince(t0) * 1000)
            } catch {
                if state == .ready {
                    refreshError = error.localizedDescription        // keep the saved data on screen
                    if shownFrom == nil { shownFrom = Date() }
                } else {
                    state = .failed(error.localizedDescription)
                }
            }
            loading = false
            refreshing = false
        }
    }

    /// The Library's fingerprint arrives separately (it may still be loading when the Catalog opens).
    func setFingerprint(_ fp: GenreFingerprint?) {
        guard !AppMode.preview else { return }    // previews keep their made-up taste rows
        guard fp != fingerprint else { return }
        fingerprint = fp
        Task { await rebuildTaste() }
    }

    /// The first item of an "Editors Picks"-like shelf, else the first item of the first shelf.
    nonisolated static func pickShowcase(_ sections: [CatalogSection]) -> CatalogPlaylist? {
        let picks = sections.first { $0.title.lowercased().contains("pick") }
        return (picks ?? sections.first)?.items.first
    }

    /// Top genres (without "Другое") matched to charts; genres with no chart are listed as skipped.
    nonisolated static func tasteMatches(_ fp: GenreFingerprint?, charts: [CatalogPlaylist])
        -> (rows: [(GenreShare, CatalogPlaylist, Bool)], skipped: [String]) {
        guard let fp else { return ([], []) }
        var rows: [(GenreShare, CatalogPlaylist, Bool)] = [], skipped: [String] = [], used = Set<String>()
        for share in fp.shares where !share.isOther {
            guard let m = GenreCharts.chart(for: share.name, in: charts) else { skipped.append(share.name); continue }
            guard used.insert(m.chart.id).inserted else { continue }     // two genres pointing at one chart
            rows.append((share, m.chart, m.related))
        }
        return (rows, skipped)
    }

    private func rebuildTaste() async {
        // Without the fingerprint yet (the Library is still loading) keep the saved rows on screen.
        guard !charts.isEmpty, fingerprint != nil else { return }
        let m = Self.tasteMatches(fingerprint, charts: charts)
        skippedGenres = m.skipped
        var rows: [TasteRow] = []
        for (share, chart, related) in m.rows {
            let ids = Array(chart.trackIds.prefix(Self.tasteRowSize))
            let tracks = (try? await hydrate(ids)) ?? []
            rows.append(TasteRow(genre: share, chart: chart, related: related, tracks: tracks))
        }
        taste = rows
        save()
    }

    /// "Перемешать": other tracks from the same charts.
    func shuffleTaste() {
        Task {
            var rows = taste
            for i in rows.indices {
                let ids = Array(rows[i].chart.trackIds.shuffled().prefix(Self.tasteRowSize))
                if let t = try? await hydrate(ids), !t.isEmpty { rows[i].tracks = t }
            }
            taste = rows
        }
    }

    /// "Удиви меня": a random track from a random genre chart.
    func surprise() async -> Track? {
        let pool = charts.filter { !$0.trackIds.isEmpty }
        for _ in 0..<3 {
            guard let chart = pool.randomElement(), let id = chart.trackIds.randomElement() else { return nil }
            if let t = try? await hydrate([id]).first, t.permalinkURL != nil { return t }
        }
        return nil
    }

    func open(chart: CatalogPlaylist) {
        openChart = chart
        openChartTracks = []
        openChartLoading = true
        Task {
            let t = (try? await hydrate(chart.trackIds)) ?? []
            guard openChart?.id == chart.id else { return }
            openChartTracks = t
            openChartLoading = false
        }
    }

    func closeChart() { openChart = nil; openChartTracks = [] }

    func search(_ query: String, filter: SearchFilter) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchToken += 1
        let token = searchToken
        guard !q.isEmpty else { results = .none; return }
        results = .loading
        Task {
            do {
                let raw = try await api.search(q, kind: filter.kind)
                guard token == searchToken else { return }
                switch filter {
                case .tracks: results = .tracks(raw.compactMap(Track.init(json:)))
                case .playlists, .albums: results = .playlists(raw.compactMap(CatalogPlaylist.init(json:)))
                case .users: results = .users(raw.compactMap(Artist.init(json:)))
                }
            } catch {
                guard token == searchToken else { return }
                results = .failed(error.localizedDescription)
            }
        }
    }

    func clearSearch() { searchToken += 1; results = .none }

    /// Bare ids -> full tracks, remembering what was already loaded.
    /// Full tracks for ids (shared cache with the Catalog), used by the Home page.
    func tracks(ids: [Int]) async -> [Track] { (try? await hydrate(ids)) ?? [] }

    private func hydrate(_ ids: [Int]) async throws -> [Track] {
        let missing = ids.filter { trackCache[$0] == nil }
        if !missing.isEmpty {
            for t in try await api.tracks(ids: missing) { trackCache[t.id] = t }
        }
        return ids.compactMap { trackCache[$0] }
    }
}
