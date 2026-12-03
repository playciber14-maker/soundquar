import Foundation
import SwiftUI

/// The native Home page. It reuses what the Library (profile, fingerprint, likes, fresh tracks, favourite
/// artists) and the Catalog (personal mixes, genre charts) already loaded, and adds:
///  - the "flow": the user's personal SoundCloud mix (its tracks),
///  - one fresh track for each favourite artist,
///  - "deeper": little-known tracks from the charts of the user's genres.
/// Saved to disk like the other pages, so it opens at once.
@MainActor
final class HomeModel: ObservableObject {
    @Published private(set) var mix: CatalogPlaylist?          // "Течение" + "Волна"
    @Published private(set) var mixTracks: [Track] = []
    @Published private(set) var secondMix: CatalogPlaylist?    // "Затоны · 02 Рекомендации для вас"
    @Published private(set) var secondMixTracks: [Track] = []
    @Published private(set) var favoriteFresh: [Int: Track] = [:]   // artist id -> one newest track
    @Published private(set) var deeper: [Track] = []
    @Published private(set) var loading = false

    private let api: SCApi
    private let catalog: CatalogModel
    private var triedDisk = false
    private var lastKey = ""

    static let cacheName = "home"
    static let deeperMaxPlays = 50_000

    struct Snapshot: Codable, Equatable {
        var mix: CatalogPlaylist?
        var mixTracks: [Track]
        var secondMix: CatalogPlaylist?
        var secondMixTracks: [Track]
        var favoriteFresh: [Int: Track]
        var deeper: [Track]
    }

    init(api: SCApi, catalog: CatalogModel) { self.api = api; self.catalog = catalog }

    /// Preview renders: show made-up data and never touch the network or the saved copy.
    func showPreview(_ s: Snapshot) {
        triedDisk = true
        mix = s.mix; mixTracks = s.mixTracks; secondMix = s.secondMix; secondMixTracks = s.secondMixTracks
        favoriteFresh = s.favoriteFresh; deeper = s.deeper
    }

    func showSaved() {
        guard !triedDisk else { return }
        triedDisk = true
        guard let s = DiskCache.load(Snapshot.self, name: Self.cacheName)?.value else { return }
        mix = s.mix; mixTracks = s.mixTracks; secondMix = s.secondMix; secondMixTracks = s.secondMixTracks
        favoriteFresh = s.favoriteFresh; deeper = s.deeper
    }

    /// Personal mixes in the Discover selections: SoundCloud-made playlists that are not genre charts,
    /// "Your Mix …" / personalized ones first.
    nonisolated static func personalMixes(_ sections: [CatalogSection]) -> [CatalogPlaylist] {
        let all = sections.flatMap(\.items).filter { $0.isSystem && !$0.isGenreChart }
        func score(_ p: CatalogPlaylist) -> Int {
            let t = (p.title + " " + p.id).lowercased()
            return t.contains("your mix") || t.contains("personalized") ? 0 : (t.contains("mix") ? 1 : 2)
        }
        var seen = Set<String>()
        return all.filter { seen.insert($0.id).inserted }.enumerated()
            .sorted { (score($0.element), $0.offset) < (score($1.element), $1.offset) }.map(\.element)
    }

    /// Little-known tracks (fewer plays than the limit) from the given tracks, each once, at most `max`.
    nonisolated static func deeperPick(_ tracks: [Track], maxPlays: Int, max: Int) -> [Track] {
        var seen = Set<Int>()
        return tracks.filter { $0.playbackCount > 0 && $0.playbackCount < maxPlays && $0.permalinkURL != nil && seen.insert($0.id).inserted }
            .prefix(max).map { $0 }
    }

    /// Rebuild from what the Library and Catalog have now. Runs again only when those inputs change.
    func update(sections: [CatalogSection], charts: [CatalogPlaylist], fingerprint: GenreFingerprint?,
                topArtists: [FavoriteArtist], force: Bool = false) {
        let key = [sections.map(\.id).joined(separator: ","), String(charts.count), fingerprint?.shares.map(\.name).joined() ?? "",
                   topArtists.map { String($0.id) }.joined(separator: ",")].joined(separator: "|")
        guard !AppMode.preview, force || key != lastKey, !loading else { return }
        lastKey = key
        loading = true
        Task {
            await build(sections: sections, charts: charts, fingerprint: fingerprint, topArtists: topArtists)
            loading = false
        }
    }

    private func build(sections: [CatalogSection], charts: [CatalogPlaylist], fingerprint: GenreFingerprint?,
                       topArtists: [FavoriteArtist]) async {
        var snap = Snapshot(mix: mix, mixTracks: mixTracks, secondMix: secondMix, secondMixTracks: secondMixTracks,
                            favoriteFresh: favoriteFresh, deeper: deeper)
        // 1. Personal mixes (their track lists come as ids; ask the mix itself when they are missing).
        let mixes = Self.personalMixes(sections)
        if let first = mixes.first {
            let full = first.trackIds.isEmpty ? ((try? await api.systemPlaylist(first.id)) ?? first) : first
            snap.mix = full
            snap.mixTracks = await catalog.tracks(ids: Array(full.trackIds.prefix(40)))
        }
        if mixes.count > 1 {
            let m = mixes[1]
            let full = m.trackIds.isEmpty ? ((try? await api.systemPlaylist(m.id)) ?? m) : m
            snap.secondMix = full
            snap.secondMixTracks = await catalog.tracks(ids: Array(full.trackIds.prefix(20)))
        } else { snap.secondMix = nil; snap.secondMixTracks = [] }

        // 2. One newest track for each favourite artist (4 requests at a time).
        var fresh: [Int: Track] = [:]
        let ids = topArtists.map(\.id)
        var next = 0
        await withTaskGroup(of: (Int, Track?).self) { group in
            func add() {
                guard next < ids.count else { return }
                let id = ids[next]; next += 1
                group.addTask { @MainActor [api] in (id, (try? await api.userTracks(id, limit: 1))?.first) }
            }
            for _ in 0..<4 { add() }
            for await (id, t) in group { if let t { fresh[id] = t }; add() }
        }
        if !fresh.isEmpty || topArtists.isEmpty { snap.favoriteFresh = fresh }

        // 3. Deeper: little-known tracks from the charts of the user's genres.
        let matched = CatalogModel.tasteMatches(fingerprint, charts: charts).rows.map(\.1)
        var pool: [Track] = []
        for chart in matched.prefix(4) {
            pool += await catalog.tracks(ids: Array(chart.trackIds.prefix(50)))
        }
        let pick = Self.deeperPick(pool.shuffled(), maxPlays: Self.deeperMaxPlays, max: 10)
        if !pick.isEmpty || matched.isEmpty { snap.deeper = pick }

        mix = snap.mix; mixTracks = snap.mixTracks; secondMix = snap.secondMix; secondMixTracks = snap.secondMixTracks
        favoriteFresh = snap.favoriteFresh; deeper = snap.deeper
        DiskCache.save(snap, name: Self.cacheName, userId: nil)
    }
}
