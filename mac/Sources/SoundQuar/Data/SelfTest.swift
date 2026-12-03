import AppKit
import Foundation
import SwiftUI
import WebKit

/// `SoundQuar --selftest` runs these checks and exits without opening a window.
enum SelfTest {
    private static var failures = 0
    private static var checks = 0

    private static func check(_ ok: Bool, _ message: String) {
        checks += 1
        if !ok { failures += 1; print("FAIL: \(message)") }
    }

    private static func track(_ genre: String?, id: Int = 1) -> Track {
        var json: [String: Any] = ["id": id, "title": "t\(id)"]
        if let genre { json["genre"] = genre }
        return Track(json: json)!
    }

    static func run() -> Int32 {
        // --- aliases collapse to one canonical name
        for g in ["Hip-Hop & Rap", "hip hop & rap", "hiphop", "Hip Hop", "Rap", " HIP-HOP  &  RAP "] {
            check(GenreStats.canonical(g)?.display == "Hip-Hop & Rap", "alias Hip-Hop: \(g)")
        }
        for g in ["Drum & Bass", "drum and bass", "DnB", "drum'n'bass", "Drum&Bass"] {
            check(GenreStats.canonical(g)?.display == "Drum & Bass", "alias Drum & Bass: \(g)")
        }
        for g in ["R&B & Soul", "RnB", "R&B", "R & B"] {
            check(GenreStats.canonical(g)?.display == "R&B & Soul", "alias R&B: \(g)")
        }
        check(GenreStats.canonical(" electronic ")?.display == "Electronic", "alias Electronic")
        check(GenreStats.canonical("Pop")?.display == "Pop", "alias Pop")

        // --- meaningless genres are "unspecified"
        for g in [nil, "", "   ", "none", "Other", ".", "-", "123", "Unknown", "x", "Другое"] as [String?] {
            check(GenreStats.canonical(g) == nil, "unspecified: \(String(describing: g))")
        }

        // --- unknown but real genres are kept, spellings group together
        check(GenreStats.canonical("Archivecore")?.display == "Archivecore", "keeps unknown genre")
        check(GenreStats.canonical("cockroach-techno")?.key == GenreStats.canonical("Cockroach Techno")?.key, "same key for spellings")

        // --- percentages always add up to 100
        let samples: [[Int]] = [[1, 1, 1], [56, 28, 6, 6, 6], [5], [3, 3], [7, 6, 5, 4, 3, 3], [1, 2, 3, 4, 5, 6, 7], [99, 1], [1, 1, 1, 1, 1, 1, 1]]
        for s in samples {
            let p = GenreStats.percentages(counts: s)
            check(p.reduce(0, +) == 100, "sum 100 for \(s) got \(p)")
            check(p.allSatisfy { $0 >= 0 }, "non-negative for \(s)")
        }
        check(GenreStats.percentages(counts: []) == [], "empty counts")
        check(GenreStats.percentages(counts: [0, 0]) == [0, 0], "zero counts")
        check(GenreStats.percentages(counts: [1, 1, 1]) == [34, 33, 33], "tie goes to the first")

        // --- fingerprint: unspecified goes to "Другое" (default)
        let mixed: [Track] =
            ["Hip-Hop & Rap", "hiphop", "Hip Hop", "rap", "HIP-HOP & RAP"].enumerated().map { track($1, id: $0) } +
            ["Drum & Bass", "dnb", "drum and bass"].enumerated().map { track($1, id: 10 + $0) } +
            [track("Pop", id: 20), track(nil, id: 21)]
        let fp = GenreStats.fingerprint(tracks: mixed)
        check(fp.totalTracks == 10 && fp.unspecified == 1, "totals \(fp.totalTracks)/\(fp.unspecified)")
        check(fp.shares.map(\.name) == ["Hip-Hop & Rap", "Drum & Bass", "Pop", "Другое"], "names \(fp.shares.map(\.name))")
        check(fp.shares.map(\.percent) == [50, 30, 10, 10], "percents \(fp.shares.map(\.percent))")
        check(fp.shares.map(\.percent).reduce(0, +) == 100, "fingerprint sums to 100")
        check(fp.shares.last?.isOther == true, "last is other")

        // --- fingerprint: unspecified left out
        let fp2 = GenreStats.fingerprint(tracks: mixed, includeUnspecified: false)
        check(fp2.shares.map(\.name) == ["Hip-Hop & Rap", "Drum & Bass", "Pop"], "names without unspecified \(fp2.shares.map(\.name))")
        check(fp2.shares.map(\.percent) == [56, 33, 11], "percents without unspecified \(fp2.shares.map(\.percent))")

        // --- more than 5 genres: top 5, rest in "Другое"
        var many: [Track] = []
        for (i, g) in ["a1", "b2", "c3", "d4", "e5", "f6", "g7"].enumerated() {
            for j in 0..<(7 - i) { many.append(track(g, id: i * 100 + j)) }
        }
        let fp3 = GenreStats.fingerprint(tracks: many)
        check(fp3.shares.count == 6 && fp3.shares.last?.name == "Другое" && fp3.shares.last?.count == 3, "top-5 + other \(fp3.shares.map { "\($0.name):\($0.count)" })")
        check(fp3.shares.map(\.percent).reduce(0, +) == 100, "top-5 sums to 100")

        // --- nothing to show
        check(GenreStats.fingerprint(tracks: []).shares.isEmpty, "empty input has no shares")
        check(GenreStats.fingerprint(tracks: [track(nil)], includeUnspecified: false).shares.isEmpty, "only unspecified, excluded")

        // --- deterministic order on ties
        let ties = GenreStats.fingerprint(tracks: [track("Zeta", id: 1), track("Alpha", id: 2)])
        check(ties.shares.map(\.name) == ["Alpha", "Zeta"], "ties sorted by name")

        // --- "month in music" stats
        func entry(_ artist: String, minutes: Double, daysAgo: Double, now: Date) -> HistoryEntry {
            let t = Track(json: ["id": Int(daysAgo * 10) + artist.count, "title": "x", "duration": minutes * 60_000,
                                 "user": ["username": artist]])!
            return HistoryEntry(track: t, playedAt: now.addingTimeInterval(-daysAgo * 86_400))
        }
        let now = Date()
        let hist = [entry("A", minutes: 3, daysAgo: 0.1, now: now), entry("A", minutes: 3, daysAgo: 2, now: now),
                    entry("B", minutes: 4, daysAgo: 5, now: now), entry("Old", minutes: 60, daysAgo: 45, now: now)]
        let ms = LibraryModel.monthStats(from: hist, now: now)
        check(ms.plays == 3, "month plays \(ms.plays)")
        check(ms.minutes == 10, "month minutes \(ms.minutes)")
        check(ms.topArtist == "A", "month top artist \(String(describing: ms.topArtist))")
        check(ms.perDay.reduce(0, +) == 3 && ms.perDay[29] == 1, "per-day buckets \(ms.perDay)")
        check(ms.spanDays == 5, "history span days \(ms.spanDays)")
        check(LibraryModel.monthStats(from: [entry("Z", minutes: 1, daysAgo: 0.2, now: now)], now: now).spanDays == 1, "span is at least 1 day")
        check(LibraryModel.monthStats(from: [entry("Z", minutes: 1, daysAgo: 29.5, now: now)], now: now).spanDays == 30, "span is capped at 30")
        check(LibraryModel.monthStats(from: [], now: now).plays == 0, "empty month")

        // --- playlists, albums, artists
        func item(_ id: Int, owner: Int, album: Bool = false, isPublic: Bool = true) -> PlaylistItem {
            PlaylistItem(libraryItem: ["type": "playlist-like", "playlist": [
                "id": id, "title": "p\(id)", "track_count": 7, "is_album": album, "public": isPublic,
                "user_id": owner, "user": ["id": owner, "username": "o\(owner)"]]])!
        }
        let lib = [item(1, owner: 42), item(2, owner: 7), item(3, owner: 7, album: true), item(4, owner: 42, album: true), item(5, owner: 42, isPublic: false)]
        let sh = LibraryModel.shelves(from: lib, meId: 42)
        check(sh.own.map(\.id) == [1, 5], "own playlists \(sh.own.map(\.id))")
        check(sh.likedPlaylists.map(\.id) == [2], "liked playlists \(sh.likedPlaylists.map(\.id))")
        check(sh.albums.map(\.id) == [3, 4], "albums \(sh.albums.map(\.id))")
        check(sh.own.last?.isPublic == false && sh.own.first?.trackCount == 7, "playlist fields")
        check(PlaylistItem(libraryItem: ["type": "system-playlist-like"]) == nil, "item without playlist is skipped")
        check(PlaylistItem(libraryItem: ["playlist": ["id": 9, "set_type": "album"]])?.isAlbum == true, "album by set_type")
        check(Artist(json: ["id": 5, "username": "ROCKET", "followers_count": 138500])?.followers == 138500, "artist parse")
        check(Artist(json: ["username": "no id"]) == nil, "artist without id is skipped")
        check(Compact.format(999) == "999" && Compact.format(1000) == "1K" && Compact.format(10700) == "10.7K"
              && Compact.format(138500) == "138.5K" && Compact.format(6_600_000) == "6.6M" && Compact.format(0) == "0", "compact numbers")

        // --- player clock
        check(Clock.format(0) == "0:00" && Clock.format(65) == "1:05" && Clock.format(3725) == "1:02:05", "clock format")
        check(Clock.format(-5) == "0:00" && Clock.format(.nan) == "0:00" && Clock.format(.infinity) == "0:00", "clock invalid values")

        // --- "open on site" does not reload a page that is already open
        func u(_ s: String) -> URL { URL(string: s)! }
        check(NavigationModel.samePage(u("https://soundcloud.com/a/b"), u("https://soundcloud.com/A/b/")), "same page: case, slash")
        check(NavigationModel.samePage(u("https://soundcloud.com/a/b?in=x"), u("https://www.soundcloud.com/a/b")), "same page: query, www")
        check(NavigationModel.samePage(u("https://soundcloud.com/a/%D1%82"), u("https://soundcloud.com/a/%D0%A2")), "same page: encoding, case")
        check(!NavigationModel.samePage(u("https://soundcloud.com/a/b"), u("https://soundcloud.com/a/c")), "different page")
        check(!NavigationModel.samePage(u("https://soundcloud.com/a/b"), u("https://soundcloud.com/a/b/sets")), "different depth")

        // --- Catalog: /mixed-selections parsing (shape copied from the live site, values invented)
        func chartJSON(_ genre: String, ids: [Int]) -> [String: Any] {
            ["kind": "system-playlist", "urn": "soundcloud:system-playlists:trending-by-genre:\(GenreStats.key(genre))",
             "title": genre, "short_title": genre, "tracks": ids.map { ["id": $0, "kind": "track"] },
             "permalink_url": "https://soundcloud.com/discover/sets/x"]
        }
        let selections: [[String: Any]] = [
            ["title": "Curated by SoundCloud", "urn": "s1", "items": ["collection": [
                ["kind": "playlist", "id": 11, "title": "Late night", "track_count": 20, "likes_count": 67,
                 "user": ["username": "SoundCloud"], "permalink_url": "https://soundcloud.com/a/sets/b"],
                ["kind": "playlist", "title": "no id, skipped"]]]],
            ["title": "Editors Picks", "urn": "s2", "items": ["collection": [
                ["kind": "playlist", "id": 12, "title": "Pick", "set_type": "album"]]]],
            ["title": "Empty", "urn": "s3", "items": ["collection": []]],
            ["title": "Trending by genre", "urn": "s4", "items": ["collection": [
                chartJSON("Hip Hop", ids: [1, 2, 3]), chartJSON("R&B", ids: [4]), chartJSON("Dubstep", ids: [5, 6]),
                chartJSON("All Genres", ids: [7]), chartJSON("Hip Hop", ids: [9])]]],
        ]
        let parsed = CatalogParse.mixedSelections(selections)
        check(parsed.sections.map(\.title) == ["Curated by SoundCloud", "Editors Picks"], "catalog shelves \(parsed.sections.map(\.title))")
        check(parsed.sections.first?.items.count == 1 && parsed.sections.first?.items.first?.likes == 67, "catalog item without id skipped")
        check(parsed.sections.last?.items.first?.isAlbum == true, "catalog album by set_type")
        check(parsed.charts.map { $0.genre ?? "" } == ["Hip Hop", "R&B", "Dubstep", "All Genres"], "genre charts, duplicates dropped")
        check(parsed.charts.first?.trackIds == [1, 2, 3], "chart track ids")
        check(CatalogModel.pickShowcase(parsed.sections)?.title == "Pick", "showcase from Editors Picks")

        // --- Catalog: your genres -> site charts
        check(GenreCharts.chart(for: "Hip-Hop & Rap", in: parsed.charts).map { $0.chart.genre! + "\($0.related)" } == "Hip Hopfalse", "Hip-Hop -> Hip Hop chart")
        check(GenreCharts.chart(for: "R&B & Soul", in: parsed.charts)?.chart.genre == "R&B", "R&B & Soul -> R&B chart")
        check(GenreCharts.chart(for: "Drum & Bass", in: parsed.charts).map { $0.chart.genre! + "\($0.related)" } == "Dubsteptrue", "D&B -> related Dubstep")
        check(GenreCharts.chart(for: "Speech", in: parsed.charts) == nil, "no chart, no related -> skipped")
        check(GenreCharts.chart(for: "All Genres", in: parsed.charts) == nil, "All Genres is never a taste match")
        let tasteFp = GenreFingerprint(shares: [
            GenreShare(name: "Hip-Hop & Rap", count: 5, percent: 50, isOther: false),
            GenreShare(name: "Drum & Bass", count: 2, percent: 20, isOther: false),
            GenreShare(name: "Speech", count: 1, percent: 10, isOther: false),
            GenreShare(name: "Phonk", count: 1, percent: 10, isOther: false),       // -> Trap (absent) -> Hip-Hop (already used)
            GenreShare(name: GenreStats.otherName, count: 1, percent: 10, isOther: true)], totalTracks: 10, unspecified: 0)
        let tm = CatalogModel.tasteMatches(tasteFp, charts: parsed.charts)
        check(tm.rows.map { $0.1.genre ?? "" } == ["Hip Hop", "Dubstep"], "taste rows \(tm.rows.map { $0.1.genre ?? "" })")
        check(tm.skipped == ["Speech"], "taste skipped \(tm.skipped)")
        check(CatalogModel.tasteMatches(nil, charts: parsed.charts).rows.isEmpty, "no fingerprint, no taste rows")

        // --- "Свежее от подписок"
        let fNow = Date(timeIntervalSince1970: 1_800_000_000)
        func iso(_ daysAgo: Double) -> String {
            let f = ISO8601DateFormatter(); return f.string(from: fNow.addingTimeInterval(-daysAgo * 86_400))
        }
        func ft(_ id: Int, created: Double?, display: Double?, link: Bool = true) -> Track {
            var j: [String: Any] = ["id": id, "title": "t\(id)", "user": ["id": id * 10, "username": "a\(id)"]]
            if let created { j["created_at"] = iso(created) }
            if let display { j["display_date"] = iso(display) }
            if link { j["permalink_url"] = "https://soundcloud.com/a/t\(id)" }
            return Track(json: j)!
        }
        let rd = ft(1, created: 10, display: 3).releaseDate(now: fNow)!
        check(abs(rd.timeIntervalSince(fNow.addingTimeInterval(-3 * 86_400))) < 2, "release date prefers display_date")
        let fut = ft(2, created: 4, display: -20).releaseDate(now: fNow)!
        check(abs(fut.timeIntervalSince(fNow.addingTimeInterval(-4 * 86_400))) < 2, "future display_date -> created_at")
        check(ft(3, created: 5, display: nil).releaseDate(now: fNow) != nil, "no display_date -> created_at")
        check(ft(4, created: nil, display: nil).releaseDate(now: fNow) == nil, "no dates -> nil")
        let feed = FreshFeed.build([ft(10, created: 70, display: nil), ft(11, created: 2, display: nil),
                                    ft(12, created: 1, display: nil), ft(11, created: 2, display: nil),
                                    ft(13, created: 5, display: nil, link: false), ft(14, created: 59, display: nil),
                                    ft(15, created: nil, display: nil)], now: fNow)
        check(feed.map(\.id) == [12, 11, 14], "fresh: window, order, no dupes, no linkless \(feed.map(\.id))")
        check(FreshFeed.build((0..<30).map { ft(100 + $0, created: Double($0), display: nil) }, now: fNow).count == 20, "fresh: at most 20")
        check(FreshFeed.artistOrder(shortcuts: [5, 2], followings: [1, 2, 3, 4, 5], cap: 60) == [5, 2, 1, 3, 4], "artist order: shortcuts first")
        check(FreshFeed.artistOrder(shortcuts: [], followings: Array(1...100), cap: 60).count == 60, "artist order: cap 60")
        let ages = [0.01, 0.5, 3, 15, 45].map { FreshFeed.age(fNow.addingTimeInterval(-$0 * 86_400), now: fNow) }
        check(ages == ["now", "12h", "3d", "2w", "1mo"], "age labels \(ages)")

        // --- stand-in covers for playlists without artwork
        check(PlaylistCover.pick([["id": 1], ["id": 2, "artwork_url": ""], ["id": 3, "artwork_url": "https://i1.sndcdn.com/a-large.jpg"],
                                  ["id": 4, "artwork_url": "https://i1.sndcdn.com/b-large.jpg"]])?.absoluteString == "https://i1.sndcdn.com/a-large.jpg",
              "cover: first track with artwork")
        check(PlaylistCover.pick([["id": 1, "artwork_url": NSNull()]]) == nil && PlaylistCover.pick([]) == nil, "cover: none available")
        check(PlaylistCover.pick([["id": 1, "user": ["avatar_url": "https://i1.sndcdn.com/avatars-z-large.jpg"]]])?.absoluteString
              == "https://i1.sndcdn.com/avatars-z-large.jpg", "cover: falls back to the uploader's avatar")
        func pl(_ id: Int, art: String?, count: Int) -> PlaylistItem {
            var p: [String: Any] = ["id": id, "track_count": count]
            if let art { p["artwork_url"] = art }
            return PlaylistItem(libraryItem: ["playlist": p])!
        }
        let need = PlaylistCover.needing([pl(1, art: nil, count: 3), pl(2, art: "https://x/y-large.jpg", count: 3),
                                          pl(3, art: nil, count: 0), pl(1, art: nil, count: 3), pl(4, art: nil, count: 1)], cap: 30)
        check(need == [1, 4], "cover: only empty-artwork, non-empty playlists, once \(need)")
        check(PlaylistCover.needing((1...50).map { pl($0, art: nil, count: 1) }, cap: 30).count == 30, "cover: at most 30 requests")

        // --- saved copies of the Library and Catalog (in a temporary folder, never the real one)
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("sq-selftest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let tr = Track(json: ["id": 7, "title": "Т", "genre": "Rap", "duration": 120000, "artwork_url": "https://i1.sndcdn.com/a-large.jpg",
                              "permalink_url": "https://soundcloud.com/a/t", "created_at": "2026-11-01T10:00:00Z",
                              "user": ["id": 3, "username": "A", "avatar_url": "https://i1.sndcdn.com/u-large.jpg"]])!
        var mstats = LibraryModel.MonthStats(); mstats.plays = 5; mstats.topArtist = "A"; mstats.perDay[29] = 5
        let libSnap = LibraryModel.Snapshot(
            profile: UserProfile(id: 42, username: "me", avatarURL: URL(string: "https://i1.sndcdn.com/me-large.jpg")),
            fingerprint: GenreFingerprint(shares: [GenreShare(name: "Hip-Hop & Rap", count: 1, percent: 100, isOther: false)], totalTracks: 1, unspecified: 0),
            recent: [tr], liked: [tr], likedPool: [tr], month: mstats,
            ownPlaylists: [PlaylistItem(libraryItem: ["playlist": ["id": 5, "title": "P", "track_count": 2, "public": false]])!],
            likedPlaylists: [], likedAlbums: [], artists: [Artist(json: ["id": 3, "username": "A", "followers_count": 10])!],
            fresh: [tr], likedCount: 1, historyCount: 1)
        let savedAt = Date(timeIntervalSince1970: 1_790_000_000)
        DiskCache.save(libSnap, name: "library", userId: 42, now: savedAt, in: tmpDir)
        let back = DiskCache.load(LibraryModel.Snapshot.self, name: "library", in: tmpDir)
        check(back?.value == libSnap, "cache: library read back equal")
        check(back?.userId == 42 && back?.savedAt == savedAt, "cache: user id and time kept")
        check(back?.value.recent.first?.createdAt == tr.createdAt && back?.value.ownPlaylists.first?.isPublic == false, "cache: dates and flags kept")
        let catSnap = CatalogModel.Snapshot(sections: parsed.sections, charts: parsed.charts, showcase: parsed.sections.first?.items.first,
                                            taste: [CatalogModel.TasteRow(genre: tasteFp.shares[0], chart: parsed.charts[0], related: false, tracks: [tr])],
                                            skippedGenres: ["Speech"])
        DiskCache.save(catSnap, name: "catalog", userId: nil, in: tmpDir)
        check(DiskCache.load(CatalogModel.Snapshot.self, name: "catalog", in: tmpDir)?.value == catSnap, "cache: catalog read back equal")
        try? Data("{not json".utf8).write(to: DiskCache.url("library", in: tmpDir))
        check(DiskCache.load(LibraryModel.Snapshot.self, name: "library", in: tmpDir) == nil, "cache: broken file ignored")
        let old = "{\"version\":0,\"savedAt\":1,\"userId\":42,\"value\":{}}"
        try? Data(old.utf8).write(to: DiskCache.url("library", in: tmpDir))
        check(DiskCache.load(LibraryModel.Snapshot.self, name: "library", in: tmpDir) == nil, "cache: other format version ignored")
        check(DiskCache.load(LibraryModel.Snapshot.self, name: "missing", in: tmpDir) == nil, "cache: no file -> nil")
        DiskCache.clear(in: tmpDir)
        check(!FileManager.default.fileExists(atPath: tmpDir.path), "cache: clear removes the folder")

        // --- volume (SoundQuar drives the sound directly, 0...100%)
        check(VolumeMath.effective(site: 0.13, app: 0.5, muted: false) == 0.5, "volume: the site's own volume is ignored")
        check(VolumeMath.effective(site: 1, app: 1, muted: true) == 0, "volume: muted is silent")
        check(VolumeMath.clamp(1.7) == 1 && VolumeMath.clamp(-0.2) == 0 && VolumeMath.clamp(.nan) == 1, "volume: clamped to 0...100%")
        check(VolumeMath.percent(0.855) == 86 && VolumeMath.percent(2) == 100 && VolumeMath.firstDirectVolume == 0.15, "volume: percent label, first value")
        check(VolumeMath.symbol(volume: 0, muted: false) == "speaker.slash.fill" && VolumeMath.symbol(volume: 0.9, muted: false) == "speaker.wave.3.fill",
              "volume: speaker icon")

        // --- Home page
        func ht(_ id: Int, artist: Int, name: String, plays: Int = 0) -> Track {
            Track(json: ["id": id, "title": "t\(id)", "playback_count": plays, "permalink_url": "https://soundcloud.com/a/t\(id)",
                         "user": ["id": artist, "username": name]])!
        }
        let homeHist = [ht(1, artist: 5, name: "B"), ht(2, artist: 7, name: "A"), ht(3, artist: 5, name: "B"), ht(4, artist: 9, name: "C"),
                    ht(5, artist: 7, name: "A"), ht(6, artist: 5, name: "B"), ht(7, artist: 0, name: "?")]
        let fav = FavoriteArtist.top(from: homeHist, limit: 2)
        check(fav.map(\.id) == [5, 7] && fav.map(\.plays) == [3, 2], "home: favourite artists by plays \(fav.map(\.id))")
        check(!FavoriteArtist.top(from: homeHist, limit: 10).contains { $0.id == 0 }, "home: tracks without an artist are skipped")
        let wf = Waveform.reduce(samples: [10, 20, 140, 70, 0, 35], height: 140, bars: 3)
        check(wf.map { ($0 * 1000).rounded() / 1000 } == [0.143, 1, 0.25], "home: waveform bars are slice peaks \(wf)")
        check(Waveform.reduce(samples: Array(repeating: 70, count: 1800), height: 140, bars: 180).count == 180, "home: waveform 1800 -> 180 bars")
        check(Waveform.reduce(samples: [], height: 140, bars: 10).isEmpty, "home: no samples, no bars")
        let deep = HomeModel.deeperPick([ht(1, artist: 1, name: "x", plays: 1_000_000), ht(2, artist: 1, name: "x", plays: 900),
                                         ht(3, artist: 1, name: "x", plays: 0), ht(2, artist: 1, name: "x", plays: 900),
                                         ht(4, artist: 1, name: "x", plays: 49_999)], maxPlays: 50_000, max: 10)
        check(deep.map(\.id) == [2, 4], "home: deeper keeps little-known tracks once \(deep.map(\.id))")
        func sp(_ urn: String, _ title: String, chart: Bool = false) -> [String: Any] {
            ["kind": "system-playlist", "urn": chart ? "soundcloud:system-playlists:trending-by-genre:\(urn)" : urn, "title": title, "short_title": title]
        }
        let mixSections = CatalogParse.mixedSelections([
            ["title": "More of what you like", "urn": "m1", "items": ["collection": [sp("soundcloud:system-playlists:daily:1", "Daily Drops"),
                                                                                    ["kind": "playlist", "id": 3, "title": "user list"]]]],
            ["title": "Made for you", "urn": "m2", "items": ["collection": [sp("soundcloud:system-playlists:personalized-tracks:1", "Your Mix 1"),
                                                                           sp("soundcloud:system-playlists:personalized-tracks:2", "Your Mix 2")]]],
            ["title": "Trending by genre", "urn": "m3", "items": ["collection": [sp("rock", "Rock", chart: true)]]]]).sections
        let mixes = HomeModel.personalMixes(mixSections)
        check(mixes.map(\.title) == ["Your Mix 1", "Your Mix 2", "Daily Drops"], "home: personal mixes first, no charts \(mixes.map(\.title))")

        // --- top-bar search goes to the Catalog's own search, once
        let navOK: (Bool, Bool, Bool) = MainActor.assumeIsolated {
            let n = NavigationModel()
            n.searchText = "  drum and bass "
            n.submitSearch()
            let first = n.page == .catalog && n.takeCatalogQuery() == "drum and bass"
            let again = n.takeCatalogQuery() == nil
            n.searchText = "   "; n.submitSearch()
            return (first, again, n.takeCatalogQuery() == nil)
        }
        check(navOK.0, "search: top bar opens the Catalog with the query")
        check(navOK.1, "search: the query is handed out once")
        check(navOK.2, "search: an empty query does nothing")

        // --- History page: grouping by day
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Moscow")!
        let hNow = ISO8601DateFormatter().date(from: "2026-11-26T15:00:00Z")!          // 18:00 in Moscow
        func he(_ id: Int, _ iso: String) -> HistoryEntry {
            HistoryEntry(track: Track(json: ["id": id, "title": "t\(id)"])!, playedAt: ISO8601DateFormatter().date(from: iso)!)
        }
        let days = HistoryDays.group([he(1, "2026-11-24T10:00:00Z"), he(2, "2026-11-26T14:00:00Z"), he(3, "2026-11-25T20:59:00Z"),
                                      he(4, "2026-11-25T21:01:00Z"), he(5, "2026-11-26T09:00:00Z")], now: hNow, calendar: cal)
        check(days.map(\.title) == ["Сегодня", "Вчера", "24 ноября"], "history: day titles \(days.map(\.title))")
        check(days.first?.entries.map(\.track.id) == [2, 5, 4], "history: today newest first, local midnight respected")
        check(days[1].entries.map(\.track.id) == [3], "history: yesterday")

        // --- Design presets: readable text, fonts present, stable preview randomness
        check(abs(Contrast.ratio(0xffffff, 0x000000) - 21) < 0.01, "contrast: white on black is 21:1")
        for p in DesignPreset.allCases {
            let t = p.tokens
            for bg in [t.contentTop, t.contentBottom, t.surface] {
                check(Contrast.ratio(t.textPrimary, bg) >= 4.5, "\(p.rawValue): main text readable on \(String(bg, radix: 16))")
                check(Contrast.ratio(t.textSecondary, bg) >= 4.5, "\(p.rawValue): secondary text readable on \(String(bg, radix: 16))")
            }
            check(Contrast.ratio(t.textMuted, t.contentTop) >= 3, "\(p.rawValue): muted text at least 3:1 (\(Contrast.ratio(t.textMuted, t.contentTop)))")
            for name in [t.fonts.title, t.fonts.display, t.fonts.body, t.fonts.label].compactMap({ $0 }) {
                check(NSFont(name: name, size: 12) != nil, "\(p.rawValue): font \(name) is installed")
            }
        }
        check(DesignPreset.allCases.map(\.title).count == Set(DesignPreset.allCases.map(\.title)).count, "presets: distinct names")
        check(stableHash("cover-1") == stableHash("cover-1") && stableHash("cover-1") != stableHash("cover-2"), "previews: stable hash")

        // --- Effects: music level from the waveform, particle randomness, cover tint
        let bars: [Double] = [0, 1, 0.5]
        check(Ambience.level(bars: bars, fraction: 0) == 0, "pulse: start of track")
        check(abs(Ambience.level(bars: bars, fraction: 0.25) - 0.5) < 1e-9, "pulse: halfway between two bars")
        check(Ambience.level(bars: bars, fraction: 2) == 0.5 && Ambience.level(bars: bars, fraction: -1) == 0, "pulse: clamped to the track")
        check(Ambience.level(bars: [], fraction: 0.5) == 0, "pulse: no waveform, no pulse")
        let rs = (0..<200).map { Backdrop.rnd($0, 3) }
        check(rs.allSatisfy { $0 >= 0 && $0 < 1 } && Set(rs).count > 150, "backdrop: random values spread in 0..<1")
        check(Backdrop.rnd(7, 2) == Backdrop.rnd(7, 2), "backdrop: same particle, same place")
        let red = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        if let c = ArtworkTint.average(red).map({ NSColor($0).usingColorSpace(.deviceRGB)! }) {
            check(c.redComponent > 0.5 && c.greenComponent < 0.3 && c.blueComponent < 0.3, "tint: red cover gives a red tint")
        } else { check(false, "tint: red cover gives a colour") }
        check(EffectsLevel.allCases.map(\.title) == ["Полные", "Спокойные", "Выкл."], "effects: three levels")

        // --- Gothic (black and white): bundled blackletter font, grey palette, English titles, cover sizes
        AppResources.registerFonts()
        if let f = NSFont(name: "UnifrakturMaguntia", size: 20) {
            check("Home Library Catalog History Settings SoundQuar Good evening".unicodeScalars
                    .allSatisfy { f.coveredCharacterSet.contains($0) }, "gothic: blackletter font draws the English titles")
        } else { check(false, "gothic: bundled blackletter font is registered") }
        let g = DesignPreset.gothic.tokens
        let gothicColors: [UInt32] = [g.sidebarTop, g.sidebarBottom, g.contentTop, g.contentBottom, g.surface, g.divider,
                                      g.textPrimary, g.textSecondary, g.textMuted, g.accent, g.accent2, g.ornament, g.onAccent]
        func isGrey(_ c: UInt32) -> Bool {
            let r: UInt32 = (c >> 16) & 255, gg: UInt32 = (c >> 8) & 255, b: UInt32 = c & 255
            return r == gg && gg == b
        }
        let greyOnly = gothicColors.allSatisfy(isGrey)
        check(greyOnly, "gothic: palette is black, white and greys only")
        check(Contrast.ratio(g.onAccent, g.accent) >= 7, "gothic: icons on the white accent are readable")
        let savedPreset = SQDesign.preset
        SQDesign.preset = .gothic
        check(SQDesign.title("История", "History") == "History", "gothic: English page titles")
        SQDesign.preset = .classic
        check(SQDesign.title("История", "History") == "История", "classic: Russian page titles")
        SQDesign.preset = savedPreset
        let a1 = URL(string: "https://i1.sndcdn.com/artworks-abc-large.jpg"), a2 = URL(string: "https://i1.sndcdn.com/artworks-abc-t300x300.jpg")
        check(Artwork.base(a1) == Artwork.base(a2) && Artwork.base(a1) != Artwork.base(URL(string: "https://i1.sndcdn.com/artworks-xyz-large.jpg")),
              "covers: same picture in different sizes is recognised")
        check(GrainTexture.frames(size: CGSize(width: 64, height: 64), count: 3).count == 3, "gothic: grain frames are drawn")

        // --- Creepy cute (light pixel style): font with Cyrillic, sprites, pixelated covers, light palette
        if let f = NSFont(name: "Pixelify Sans", size: 14) ?? NSFontManager.shared.font(withFamily: "Pixelify Sans", traits: [], weight: 5, size: 14) {
            check("Библиотека История rawr >_< x_x".unicodeScalars.allSatisfy { f.coveredCharacterSet.contains($0) },
                  "cute: pixel font draws Russian text and emoticons")
        } else { check(false, "cute: bundled pixel font is registered") }
        for sp in Sprite.allCases {
            let even = Set(sp.rows.map(\.count)).count == 1
            let known = sp.rows.joined().allSatisfy { $0 == "." || Sprite.colors[$0] != nil }
            check(even && known && PixelArt.image(sp, scale: 2) != nil, "cute: sprite \(sp.rawValue) is whole")
        }
        let big = NSImage(size: NSSize(width: 300, height: 200), flipped: false) { r in NSColor.systemPink.setFill(); r.fill(); return true }
        check(CoverPixels.shrink(big, to: 18).map { Int($0.representations.first?.pixelsWide ?? 0) } == 18, "cute: covers shrink to 18 pixels")
        check(DesignPreset.cute.tokens.light && !DesignPreset.gothic.tokens.light && DesignPreset.cute.tokens.ink == 0x000000,
              "cute: light preset draws faint lines in black")

        // --- Site themes: every preset's stylesheet for soundcloud.com is bundled
        for p in DesignPreset.allCases {
            check(AppResources.string("themes/\(p.tokens.siteCSS).css")?.isEmpty == false, "\(p.rawValue): site theme \(p.tokens.siteCSS).css is bundled")
        }
        check(DesignPreset.defaultForNewInstalls == .gothic, "new installs start with the gothic preset")

        // --- Smooth UI (stage 18): the position alone does not redraw pages; covers are prepared off the main thread
        do {
            var a = TrackState(); a.title = "x"; a.position = 10
            var b = a; b.position = 11
            var c = a; c.playing = true
            check(a.sameExceptPosition(b) && !a.sameExceptPosition(c), "player: a new position alone is not a change for the pages")
            let side = 64
            if let ctx = CGContext(data: nil, width: side, height: side / 2, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.setFillColor(CGColor(red: 1, green: 0.2, blue: 0.5, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side / 2))
                let img = ctx.makeImage()!
                let tiny = ImageCache.variant(img, .tiny)
                check(tiny?.width == CoverPixels.cells && tiny?.height == CoverPixels.cells, "covers: tiny version is \(CoverPixels.cells)x\(CoverPixels.cells) even from a wide picture")
                var px = [UInt8](repeating: 0, count: 4)
                if let mono = ImageCache.variant(img, .mono),
                   let m = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    m.draw(mono, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    check(abs(Int(px[0]) - Int(px[1])) < 6 && abs(Int(px[1]) - Int(px[2])) < 6, "covers: gothic version is black and white (\(px[0]),\(px[1]),\(px[2]))")
                } else { check(false, "covers: gothic version is made") }
                // Glitchcore: the blown-out version is more saturated than the original
                var hp = [UInt8](repeating: 0, count: 4)
                if let hot = ImageCache.variant(img, .hot),
                   let m = CGContext(data: &hp, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    m.draw(hot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                    let spread = Int(hp[0]) - Int(hp[1])
                    check(spread > 255 - 51, "covers: glitchcore version is more saturated (\(hp[0]),\(hp[1]),\(hp[2]))")
                } else { check(false, "covers: glitchcore version is made") }
            }
        }
        check(AppResources.string("themes/hide-site-player.css")?.contains("html.sq-v2 #content, html.sq-v2 .l-content { padding-bottom: 0") == true
              && AppResources.string("themes/hide-header.css")?.contains("html.sq-v2 body { grid-template-rows: 0px") == true,
              "logged-in pages: nothing pushes SoundCloud's page frame down")
        // --- Stage 20: optimistic Play/Pause and skip
        do {
            let now = Date()
            var cur = TrackState(); cur.title = "A"; cur.playing = true          // the bar after pressing Play
            var expect: Bool? = true
            var page = cur; page.playing = false                                  // the page has not caught up yet
            Optimistic.merge(&page, current: cur, expect: &expect, until: now.addingTimeInterval(1), skipUntil: .distantPast, now: now)
            check(page.playing && expect == true, "optimistic: a late report does not flip the button back while waiting")
            var ok = cur; ok.playing = true
            Optimistic.merge(&ok, current: cur, expect: &expect, until: now.addingTimeInterval(1), skipUntil: .distantPast, now: now)
            check(ok.playing && expect == nil, "optimistic: the page agreeing ends the wait")
            expect = true
            var late = cur; late.playing = false
            Optimistic.merge(&late, current: cur, expect: &expect, until: now.addingTimeInterval(-0.1), skipUntil: .distantPast, now: now)
            check(!late.playing && expect == nil, "optimistic: after 1.5 s the page's state wins (rollback)")
            var skipping = cur; skipping.skipping = true
            var same = cur; var e2: Bool? = nil
            Optimistic.merge(&same, current: skipping, expect: &e2, until: .distantPast, skipUntil: now.addingTimeInterval(1), now: now)
            check(same.skipping, "optimistic: next pressed, same title reported: still dimmed")
            var next = cur; next.title = "B"
            Optimistic.merge(&next, current: skipping, expect: &e2, until: .distantPast, skipUntil: now.addingTimeInterval(1), now: now)
            check(!next.skipping, "optimistic: the new track ends the skip state")
        }
        check(MainActor.assumeIsolated { ScrollActivity.touch(); return ScrollActivity.active },
              "scrolling: hover effects pause while a page scrolls")
        check(AppResources.string("bridge.js")?.contains("MutationObserver") == true
              && AppResources.string("bridge.js")?.contains("resend:") == true, "bridge: reports at once on player changes, can resend")

        // --- Launch screen: the ASCII hands animation is bundled and plays about 6.4 s once
        if let u = AppResources.url(SplashOverlay.resource) {
            let d = SplashOverlay.duration(of: u)
            check(abs(d - 6.4) < 0.2, "splash: one loop of the hands animation is \(d) s")
        } else { check(false, "splash: \(SplashOverlay.resource) is bundled") }
        check(AppResources.url("splash/hands_logo_first.png").flatMap(NSImage.init(contentsOf:))?.size.width ?? 0 > 0,
              "splash: the first frame (shown until the video starts) is bundled")

        // --- Stage 21: the playlist page
        do {
            let json: [String: Any] = [
                "id": 7, "title": "Mix", "track_count": 4, "duration": 600_000, "likes_count": 12,
                "permalink_url": "https://soundcloud.com/owner/sets/night-drive",
                "tracks": [["id": 1, "title": "A", "user": ["username": "Ann"]], ["id": 2, "title": "B"],
                           ["id": 3], ["id": 2, "title": "B"], ["id": 4]],
            ]
            let p = PlaylistParse.parse(json)
            check(p.ids == [1, 2, 3, 4], "playlist: ids in order, duplicates dropped (\(p.ids))")
            check(p.full.map(\.id) == [1, 2], "playlist: stubs without a title are not full tracks")
            check(p.trackCount == 4 && p.durationMs == 600_000 && p.likes == 12, "playlist: header numbers")
            check(PlaylistParse.missing(ids: p.ids, loaded: [1, 2]) == [3, 4], "playlist: missing ids in order")
            check(PlaylistParse.missing(ids: Array(1...120), loaded: [], limit: 50).count == 50, "playlist: batches of 50")
            let list = [Track(json: ["id": 9, "title": "Midnight City", "user": ["username": "M83"]])!,
                        Track(json: ["id": 10, "title": "Other", "user": ["username": "Ann"]])!]
            check(PlaylistParse.filter(list, query: "  midnight m83 ").map(\.id) == [9], "playlist search: words in title + artist")
            check(PlaylistParse.filter(list, query: "ann").map(\.id) == [10], "playlist search: by artist")
            check(PlaylistParse.filter(list, query: "").count == 2, "playlist search: empty query shows all")
            check(PlaylistParse.durationText(4_320_000) == "1 ч 12 мин" && PlaylistParse.durationText(2_040_000) == "34 мин",
                  "playlist: duration text")
            let tr = URL(string: "https://soundcloud.com/ann/song")
            check(PlaylistContext.url(track: tr, playlist: URL(string: "https://soundcloud.com/owner/sets/night-drive"))?.absoluteString
                  == "https://soundcloud.com/ann/song?in=owner/sets/night-drive", "playlist: track opened inside the playlist")
            check(PlaylistContext.url(track: tr, playlist: nil) == tr
                  && PlaylistContext.url(track: tr, playlist: URL(string: "https://soundcloud.com/owner")) == tr,
                  "playlist: no context without a /sets/ address")
            check(PlaylistContext.url(track: URL(string: "https://soundcloud.com/ann/song?in=old/sets/a"),
                                      playlist: URL(string: "https://soundcloud.com/owner/sets/b"))?.absoluteString
                  == "https://soundcloud.com/ann/song?in=owner/sets/b", "playlist: an old context is replaced")
            check(PlaylistContext.rowURL(track: tr, playlist: URL(string: "https://soundcloud.com/owner/sets/night-drive?si=1"))?.absoluteString
                  == "https://soundcloud.com/owner/sets/night-drive#sq-row=/ann/song", "playlist: row start address")
            check(PlaylistContext.rowURL(track: tr, playlist: URL(string: "https://soundcloud.com/owner")) == nil
                  && PlaylistContext.rowURL(track: nil, playlist: URL(string: "https://soundcloud.com/o/sets/a")) == nil,
                  "playlist: no row start without a playlist page")
            let chart = CatalogPlaylist(json: ["kind": "system-playlist", "urn": "soundcloud:system-playlists:trending-by-genre:x",
                                               "title": "Trending", "short_title": "Hip Hop", "tracks": [["id": 1]]])!
            let r = PlaylistRef(chart)
            check(r.kind == .chart && r.isSystem && r.title == "Чарт «Hip Hop»", "playlist: a genre chart opens as a chart")
        }

        // --- Stage 19: Y2K (light) and Glitchcore (dark)
        check(DesignPreset.y2k.tokens.light && !DesignPreset.glitch.tokens.light, "y2k is light, glitchcore is dark")
        check(Contrast.ratio(DesignPreset.y2k.tokens.onAccent, DesignPreset.y2k.tokens.accent) >= 4.5
              && Contrast.ratio(DesignPreset.glitch.tokens.onAccent, DesignPreset.glitch.tokens.accent) >= 4.5,
              "y2k/glitchcore: icons on the accent are readable")
        check(AppResources.string("themes/y2k.css")?.contains("invert(1)") == true
              && AppResources.string("themes/y2k.css")?.contains("#e0b027") == true, "y2k: site theme inverts the page, blue written inverted")
        check(AppResources.string("themes/glitchcore.css")?.contains(".MuiChip-root { background-color: #39ff6a") == true,
              "glitchcore: comment time chips are acid green")
        check(Sparkle().path(in: CGRect(x: 0, y: 0, width: 10, height: 12)).boundingRect.width > 9.9, "y2k: sparkle fills its frame")
        check(AppResources.string("themes/creepycute.css")?.contains("invert(1)") == true, "cute: site theme inverts the page and the pictures back")
        check(AppResources.string("themes/creepycute.css")?.contains(".MuiChip-root { background-color: #00b065") == true,
              "cute: comment time chips are pink on logged-in pages")

        // --- Shell: the page leaves room for the player bar; presets have their own search prompt
        check(PlayerBar.height >= 100 && PlayerBar.height <= 140, "player bar height in range (\(PlayerBar.height))")
        check(SidebarView.railWidth < SidebarView.openWidth, "sidebar: rail narrower than the slid-out menu")

        // --- A cover view given another address (the player bar on a track change) shows the new picture
        MainActor.assumeIsolated { nativePlayerCheck() }
        streamPickCheck()
        playQueueCheck()
        MainActor.assumeIsolated { nativePlaybackCheck() }
        MainActor.assumeIsolated { playlistLoaderCheck() }
        MainActor.assumeIsolated { playerReliabilityCheck() }
        MainActor.assumeIsolated { likeCheck() }
        MainActor.assumeIsolated { coverSwitchCheck() }
        MainActor.assumeIsolated { shuffleBridgeCheck() }
        MainActor.assumeIsolated { playlistRowCheck() }

        print(failures == 0 ? "SELFTEST OK (\(checks) checks)" : "SELFTEST FAILED: \(failures) of \(checks) checks")
        return failures == 0 ? 0 : 1
    }

    /// Renders made-up covers (no network): A then switched to B in the same view, and B in a fresh view.
    /// bridge.js on a model of the site player: reads the shuffle button and switches it both ways.
    @MainActor private static func shuffleBridgeCheck() {
        guard let bridge = AppResources.string("bridge.js") else { check(false, "shuffle: bridge.js bundled"); return }
        let html = """
        <html><body><div class="playControls"><div class="playControls__play"></div>
        <button class="shuffleControl sc-button m-shuffling" title="Shuffle"
          onclick="this.classList.toggle('m-shuffling')"></button></div></body></html>
        """
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        wv.loadHTMLString(html, baseURL: URL(string: "https://soundcloud.com/"))
        func js(_ code: String) -> Any? {
            var out: Any?, done = false
            wv.evaluateJavaScript(code) { r, _ in out = r; done = true }
            let end = Date().addingTimeInterval(3)
            while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return out
        }
        let end = Date().addingTimeInterval(5)
        while wv.isLoading && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        _ = js(bridge)
        func state() -> (on: Bool, can: Bool) {
            guard let t = js("window.__cumulus.debug()") as? String, let d = t.data(using: .utf8),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return (false, false) }
            return ((o["shuffle"] as? Bool) ?? false, (o["canShuffle"] as? Bool) ?? false)
        }
        let first = state()
        check(first.can && first.on, "shuffle: the site's shuffle (on) is read")
        check(js("window.__cumulus.setShuffle(false)") as? String == "ok", "shuffle: switch off accepted")
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        check(!state().on, "shuffle: switched off")
        _ = js("window.__cumulus.setShuffle(false)")
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        check(!state().on, "shuffle: asking for the same state does not toggle it")
        _ = js("window.__cumulus.setShuffle(true)")
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        check(state().on, "shuffle: switched on again")
    }

    /// bridge.js on a model of a playlist page (rows load 15 at a time on scrolling, a row's Play button
    /// shows only while hovered): "#sq-row=" finds the 25th track and presses its own Play button.
    @MainActor private static func playlistRowCheck() {
        guard let bridge = AppResources.string("bridge.js") else { check(false, "row: bridge.js bundled"); return }
        let html = """
        <html><head><style>.trackItem__play{display:none}.trackItem.hover .trackItem__play{display:block}
        .trackList__item{height:48px}</style></head><body><h1>Set</h1><div class="playControls"></div>
        <div class="trackList"></div><script>
        window.__clicked = '';
        var list = document.querySelector('.trackList'), n = 0;
        function more() { for (var k = 0; k < 15 && n < 49; k++) { n++;
          var li = document.createElement('div'); li.className = 'trackList__item';
          li.innerHTML = '<div class="trackItem"><div class="trackItem__play"><a class="sc-button-play playButton" title="Play" ' +
            'style="display:inline-block;width:24px;height:24px" onclick="window.__clicked=\\'t' + n + '\\'"></a></div>' +
            '<a class="trackItem__trackTitle" href="/a/t' + n + '?in=owner/sets/x">T</a></div>';
          li.firstChild.addEventListener('mouseover', function () { this.classList.add('hover'); });
          list.appendChild(li); } }
        more();
        window.addEventListener('scroll', function () {
          if (innerHeight + scrollY >= document.body.scrollHeight - 10) setTimeout(more, 100); });
        </script></body></html>
        """
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 500))
        wv.loadHTMLString(html, baseURL: URL(string: "https://soundcloud.com/owner/sets/x"))
        func js(_ code: String) -> Any? {
            var out: Any?, done = false
            wv.evaluateJavaScript(code) { r, _ in out = r; done = true }
            let end = Date().addingTimeInterval(3)
            while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            return out
        }
        let end = Date().addingTimeInterval(5)
        while wv.isLoading && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        _ = js(bridge)
        check(js("document.querySelectorAll('.trackList__item').length") as? Int == 15, "row: the model starts with 15 rows")
        _ = js("window.__cumulus.playUrl('https://soundcloud.com/owner/sets/x#sq-row=/a/t25')")
        let stop = Date().addingTimeInterval(6)
        while (js("window.__clicked") as? String ?? "").isEmpty && Date() < stop {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let clicked = js("window.__clicked") as? String ?? ""
        check(clicked == "t25", "row: the 25th track's own Play button is pressed after loading more rows (\(clicked))")
        _ = js("try { sessionStorage.clear() } catch (e) {}")
    }

    // MARK: Reliability of the own player (step N4)

    @MainActor private static func playerReliabilityCheck() {
        struct Boom: Error {}
        let fast = RetryPolicy(delays: [0.01, 0.01, 0.01])
        let long = toneFile(seconds: 3.0, name: "rel-long")
        defer { try? FileManager.default.removeItem(at: long) }

        // errors that retrying cannot fix fail at once; others still use the whole ladder
        for (label, err, expected) in [("preview only", StreamError.previewOnly as Error, 1), ("no media", StreamError.noMedia, 1),
                                       ("no playable format", StreamError.noPlayableFormat, 1), ("bad address", StreamError.badAddress, 4),
                                       ("http 404", SCApi.ApiError.http("http_404"), 1), ("http 403", SCApi.ApiError.http("http_403"), 1),
                                       ("http 500", SCApi.ApiError.http("http_500"), 4), ("network", Boom(), 4)] {
            let pl = NativePlayer(policy: fast); pl.setVolume(0)
            var calls = 0
            pl.load { calls += 1; throw err }
            pump(6) { if case .failed = pl.status { return true }; return false }
            var failed = false
            if case .failed = pl.status { failed = true }
            check(failed && calls == expected, "reliability: \(label) asks \(expected)x then fails (asked \(calls), \(pl.status))")
            pl.stop()
        }
        // nothing starts in time: failed (the caller hands the track to the site), not a silent hang
        do {
            let pl = NativePlayer(policy: RetryPolicy(delays: [0.01], startTimeout: 0.4)); pl.setVolume(0)
            pl.load { try? await Task.sleep(nanoseconds: 3_000_000_000); return long }
            pump(2) { if case .failed = pl.status { return true }; return false }
            var failed = false
            if case .failed(let why) = pl.status { failed = why.contains("не начал") }
            check(failed, "reliability: a track that never starts fails after the start timeout (\(pl.status))")
            pl.stop()
            let ok = NativePlayer(policy: RetryPolicy(delays: [0.01], startTimeout: 0.6)); ok.setVolume(0)
            ok.load { long }
            pump(2) { ok.status == .playing }
            pump(1) { false }
            check(ok.status == .playing, "reliability: a track that starts in time is not cut by the timeout (\(ok.status))")
            ok.stop()
        }
        // a long pause asks for a fresh address; a short one does not
        do {
            var clock = Date(timeIntervalSince1970: 5000), calls = 0
            let pl = NativePlayer(policy: RetryPolicy(delays: [0.01], staleAfter: 600), now: { clock }); pl.setVolume(0)
            pl.load { calls += 1; return long }
            pump(6) { pl.status == .playing && pl.position > 0.6 }
            pl.pause()
            let at = pl.position
            clock = clock.addingTimeInterval(30)
            pl.play()
            pump(1) { false }
            check(calls == 1 && pl.status == .playing, "reliability: a short pause continues with the same address (\(calls))")
            pl.pause()
            let at2 = pl.position
            clock = clock.addingTimeInterval(700)
            pl.play()
            pump(6) { calls == 2 && pl.status == .playing }
            check(calls == 2 && pl.status == .playing && pl.position >= at2 - 0.2 && at2 >= at, "reliability: a long pause asks for a fresh address and goes on from the same place (calls \(calls), \(pl.position) vs \(at2))")
            pl.stop()
        }
        // a stream that breaks or stalls is loaded again from where it stood, at most 3 times in a row
        do {
            var calls = 0
            let pl = NativePlayer(policy: fast); pl.setVolume(0)
            pl.load { calls += 1; return long }
            pump(6) { pl.status == .playing && pl.position > 0.5 }
            let before = pl.position
            pl.recoverFromStall()
            check(pl.status == .loading, "reliability: a stalled stream goes back to loading (\(pl.status))")
            pump(2) { calls == 2 }
            check(calls == 2, "reliability: a stalled stream is asked for again (\(calls))")
            pump(6) { pl.status == .playing }
            check(pl.status == .playing && pl.position >= before - 0.3, "reliability: and goes on from the same place (\(pl.position) vs \(before))")
            for _ in 0..<2 { pl.recoverFromStall(); pump(6) { pl.status == .playing } }
            check(calls == 4, "reliability: three recoveries in a row (\(calls))")
            pl.recoverFromStall()
            var failed = false
            if case .failed = pl.status { failed = true }
            check(failed && calls == 4, "reliability: the fourth gives up (\(pl.status))")
            pl.stop()
        }
    }

    // MARK: Likes in the own player (step N3)

    @MainActor private static func likeCheck() {
        struct Boom: Error {}
        let a = track(nil, id: 1), b = track(nil, id: 2)

        // pure parts
        let page = SCApi.parseLikedIds(["collection": [5, 6, "x", 7], "next_href": "https://api-v2.soundcloud.com/x"])
        check(page.ids == [5, 6, 7] && page.next != nil && SCApi.parseLikedIds([:]).ids.isEmpty && SCApi.parseLikedIds(["collection": [1], "next_href": NSNull()]).next == nil,
              "like: ids page parsed")
        check((try? SCApi.checkLikeResult("ok")) != nil, "like: ok is success")
        var codes: [String] = []
        for r in [#"{"__sqError":"http_403"}"#, #"{"__sqError":"bad_id"}"#, "no_bridge", ""] as [String?] + [nil] {
            do { try SCApi.checkLikeResult(r) } catch { codes.append(String(describing: error)) }
        }
        check(codes.count == 5 && codes[0].contains("http_403") && codes[1].contains("bad_id"), "like: refusals are errors (\(codes))")

        // LikeStore: read once, refresh when old, a failed re-read keeps the old list, one read for parallel questions
        do {
            var fetches = 0, fail = false, clock = Date(timeIntervalSince1970: 1000)
            let store = LikeStore(maxAge: 120, now: { clock }, fetch: { fetches += 1; if fail { throw Boom() }; return [1, 3] })
            var r1: Bool?, r2: Bool?, r3: Bool?, done = 0
            Task { @MainActor in r1 = await store.isLiked(1); done += 1 }
            Task { @MainActor in r2 = await store.isLiked(2); done += 1 }
            pump(2) { done == 2 }
            check(r1 == true && r2 == false && fetches == 1, "like store: read once for parallel questions (\(String(describing: r1)), \(String(describing: r2)), \(fetches))")
            store.set(2, on: true); store.set(1, on: false)
            Task { @MainActor in r3 = await store.isLiked(2); done += 1 }
            pump(1) { done == 3 }
            check(r3 == true && fetches == 1, "like store: a like made here is known at once")
            clock = clock.addingTimeInterval(200); fail = true
            var r4: Bool?
            Task { @MainActor in r4 = await store.isLiked(3); done += 1 }
            pump(1) { done == 4 }
            check(fetches == 2 && r4 == true, "like store: old list is read again; a failed read keeps the old one (\(fetches))")
            let none = LikeStore(fetch: { throw Boom() })
            var r5: Bool? = true, d5 = false
            Task { @MainActor in r5 = await none.isLiked(1); d5 = true }
            pump(1) { d5 }
            check(d5 && r5 == nil, "like store: unknown when the first read fails")
        }
        // the player's heart: shows the account's state, flips at once, writes, goes back and tells on failure, ignores double presses
        do {
            let short = toneFile(seconds: 3.0, name: "lk-long")
            defer { try? FileManager.default.removeItem(at: short) }
            var written: [(Int, Bool)] = [], notices: [String] = [], fail = false, gate = false
            let backend = LikeBackend(isLiked: { $0 == 1 ? true : false },
                                      set: { t, on in
                                          written.append((t.id, on))
                                          while !gate { try? await Task.sleep(nanoseconds: 20_000_000) }
                                          if fail { throw Boom() }
                                      })
            let pb = NativePlayback(policy: RetryPolicy(delays: [0.01, 0.01, 0.01]), resolve: { _ in short }, report: { _ in }, likes: backend)
            pb.setVolume(0)
            pb.onNotice = { notices.append($0) }
            pb.start(a, in: [a, b], shuffle: false)
            check(pb.state.canLike, "like: the heart is available")
            pump(1) { pb.state.liked }
            check(pb.state.liked, "like: a liked track shows a full heart")
            pb.toggleLike()
            check(!pb.state.liked, "like: unliking flips at once")
            pump(0.5) { written.count == 1 }
            check(written.count == 1, "like: unliking writes (\(written.count))")
            pb.toggleLike()
            pump(0.3) { false }
            check(!pb.state.liked && written.count == 1, "like: a second press while the first is on its way is ignored (\(written.count))")
            gate = true; pump(0.5) { false }
            check(!pb.state.liked && notices.isEmpty && written.first?.0 == 1 && written.first?.1 == false, "like: success keeps the new state")
            // failure: back to the old state with a message
            fail = true
            pb.toggleLike()
            check(pb.state.liked, "like: liking flips at once")
            pump(0.5) { written.count == 2 }
            check(written.count == 2, "like: liking writes (\(written.count))")
            pump(1) { !notices.isEmpty }
            check(!pb.state.liked && notices == ["Не удалось поставить лайк."], "like: a refused like goes back and says so (\(notices))")
            // next track: its own state is read
            fail = false
            pb.next()
            pump(1) { pb.state.title == "t2" }
            check(pb.state.title == "t2" && !pb.state.liked, "like: the next track shows its own state")
            pb.deactivate()
        }
        // without a backend there is no heart
        do {
            let short = toneFile(seconds: 0.5, name: "lk-none")
            defer { try? FileManager.default.removeItem(at: short) }
            let pb = NativePlayback(resolve: { _ in short }, report: { _ in })
            pb.setVolume(0)
            pb.start(a, in: [a], shuffle: false)
            pb.toggleLike()
            check(!pb.state.canLike && !pb.state.liked, "like: no backend, no heart")
            pb.deactivate()
        }
        // a like made through the API while the site plays: its state is overridden for that track only
        do {
            let u1 = URL(string: "https://soundcloud.com/a/b")!, u2 = URL(string: "https://soundcloud.com/a/c")!
            var s = TrackState(); s.trackURL = u1; s.liked = false
            check(LikeOverride(url: u1, liked: true).apply(to: &s) && s.liked, "like override: applies to its own track")
            var other = TrackState(); other.trackURL = u2; other.liked = false
            check(!LikeOverride(url: u1, liked: true).apply(to: &other) && !other.liked, "like override: ends when the track changes")
            var none = TrackState(); none.liked = true
            check(!LikeOverride(url: u1, liked: false).apply(to: &none) && none.liked, "like override: no track address, no override")
        }
        // the library follows a like made in the player
        do {
            let me = UserProfile(id: 9, username: "u", avatarURL: nil)
            let snap = LibraryModel.Snapshot(profile: me, fingerprint: nil, recent: [], liked: [b], likedPool: [b], month: LibraryModel.MonthStats(),
                                             ownPlaylists: [], likedPlaylists: [], likedAlbums: [], artists: [], fresh: [], likedCount: 1, historyCount: 0)
            let lib = LibraryModel(api: SCApi()); lib.showPreview(snap)
            lib.noteLike(a, on: true)
            check(lib.liked.map(\.id) == [1, 2] && lib.likedPool.map(\.id) == [1, 2] && lib.likedCount == 2, "library: a like adds the track at the front")
            lib.noteLike(a, on: true)
            check(lib.likedCount == 2 && lib.liked.count == 2, "library: liking twice counts once")
            lib.noteLike(b, on: false)
            check(lib.liked.map(\.id) == [1] && lib.likedCount == 1, "library: an unlike removes the track")
            lib.noteLike(b, on: false)
            check(lib.likedCount == 1, "library: unliking a track that was not liked changes nothing")
        }
        // the page-side write (api-bridge.js): only PUT / DELETE on the user's own track_likes path, only for plain numbers
        do {
            guard let bridgeJS = AppResources.string("api-bridge.js") else { check(false, "like: api-bridge.js missing"); return }
            let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
            wv.loadHTMLString("<html><body></body></html>", baseURL: URL(string: "https://soundcloud.com/"))
            var end = Date().addingTimeInterval(5)
            while wv.isLoading && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            func js(_ code: String, _ args: [String: Any] = [:]) -> Any? {
                var out: Any?, done = false
                wv.callAsyncJavaScript(code, arguments: args, in: nil, in: .page) { r in
                    if case .success(let v) = r { out = v }
                    done = true
                }
                end = Date().addingTimeInterval(4)
                while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
                return out
            }
            _ = js("window.__calls = []; window.fetch = function (u, init) { window.__calls.push([String(u), (init && init.method) || 'GET', !!(init && init.body)]); return Promise.resolve({ ok: window.__ok !== false, status: window.__ok === false ? 403 : 200, text: function () { return Promise.resolve('{}'); } }); };")
            _ = js(bridgeJS)
            _ = js("await window.fetch('https://api-v2.soundcloud.com/me?client_id=abc&app_version=1&app_locale=en', { headers: { Authorization: 'OAuth x' } }); window.__calls = [];")
            func calls() -> [[Any]] { (js("return window.__calls;") as? [[Any]]) ?? [] }
            let put = js("return await window.__sqLike(11, 22, true);") as? String
            let del = js("return await window.__sqLike(11, 22, false);") as? String
            let c = calls()
            check(put == "ok" && del == "ok" && c.count == 2 && (c[0][1] as? String) == "PUT" && (c[1][1] as? String) == "DELETE"
                  && (c[0][0] as? String ?? "").hasPrefix("https://api-v2.soundcloud.com/users/11/track_likes/22") && (c[0][2] as? Bool) == false,
                  "like bridge: PUT to like, DELETE to unlike, on the user's own path, no body (\(c))")
            _ = js("window.__calls = [];")
            var bad: [String] = []
            for (u, t) in [("0", "5"), ("11", "-1"), ("11; x", "5"), ("11", "5/../../me"), ("1.5", "5"), ("", "5")] as [(String, String)] {
                bad.append(js("return await window.__sqLike(u, t, true);", ["u": u, "t": t]) as? String ?? "nil")
            }
            check(calls().isEmpty && bad.allSatisfy { $0.contains("bad_id") }, "like bridge: anything but plain numbers is refused without a request (\(bad))")
            _ = js("window.__ok = false;")
            let refused = js("return await window.__sqLike(11, 22, true);") as? String
            check((refused ?? "").contains("http_403"), "like bridge: a refusal comes back as an error (\(refused ?? "nil"))")
        }
    }

    // MARK: Whole playlists (step N2)

    @MainActor private static func playlistLoaderCheck() {
        struct Boom: Error {}
        func full(_ id: Int) -> [String: Any] { ["id": id, "title": "t\(id)"] }
        func stub(_ id: Int) -> [String: Any] { ["id": id] }
        func ids(_ b: [[Track]]) -> [[Int]] { b.map { $0.map(\.id) } }
        let json: [String: Any] = ["tracks": [full(1), full(2), stub(3), stub(4), stub(5), stub(6), stub(3)]]
        let gone: Set<Int> = [6]                                        // a deleted track: the answer simply lacks it

        // first the full tracks, then the stubs in groups, in order; duplicates and missing tracks vanish
        do {
            var batches: [[Track]] = [], asked: [[Int]] = [], finished = false, failed = false
            Task { @MainActor in
                do {
                    try await PlaylistLoader.run(json: json, batch: 2,
                        fetch: { chunk in asked.append(chunk); return chunk.filter { !gone.contains($0) }.map { track(nil, id: $0) } },
                        onBatch: { batches.append($0); return true })
                } catch { failed = true }
                finished = true
            }
            pump(3) { finished }
            check(finished && !failed && ids(batches) == [[1, 2], [3, 4], [5]] && asked == [[3, 4], [5, 6]],
                  "playlist: full tracks first, then the rest in groups (\(ids(batches)), asked \(asked))")
        }
        // the caller stops after the first batch: nothing more is fetched
        do {
            var asked = 0, batches = 0, finished = false
            Task { @MainActor in
                try? await PlaylistLoader.run(json: json, batch: 2, fetch: { _ in asked += 1; return [] }, onBatch: { _ in batches += 1; return false })
                finished = true
            }
            pump(3) { finished }
            check(batches == 1 && asked == 0, "playlist: stopping after the first batch fetches nothing (\(batches), \(asked))")
        }
        // only stubs (a mix): the first group is the first batch
        do {
            var batches: [[Track]] = [], finished = false
            Task { @MainActor in
                try? await PlaylistLoader.run(json: ["tracks": [stub(7), stub(8), stub(9)]], batch: 2,
                    fetch: { chunk in chunk.map { track(nil, id: $0) } }, onBatch: { batches.append($0); return true })
                finished = true
            }
            pump(3) { finished }
            check(ids(batches) == [[7, 8], [9]], "playlist: only stubs: groups of the fetch (\(ids(batches)))")
        }
        // a failing group: the error comes out, what was handed over before stays
        do {
            var batches: [[Track]] = [], failed = false, finished = false
            Task { @MainActor in
                do { try await PlaylistLoader.run(json: json, batch: 2, fetch: { _ in throw Boom() }, onBatch: { batches.append($0); return true }) }
                catch { failed = true }
                finished = true
            }
            pump(3) { finished }
            check(failed && ids(batches) == [[1, 2]], "playlist: a failing group throws after the first batch (\(ids(batches)))")
        }
        // an empty playlist: no batch at all
        do {
            var batches = 0, finished = false
            Task { @MainActor in
                try? await PlaylistLoader.run(json: ["tracks": []], fetch: { _ in [] }, onBatch: { _ in batches += 1; return true })
                finished = true
            }
            pump(2) { finished }
            check(finished && batches == 0, "playlist: empty playlist hands over nothing")
        }
        // paths: a user's playlist by number, a SoundCloud-made one by urn
        var ref = PlaylistRef(PlaylistItem(libraryItem: ["playlist": ["id": 123, "title": "x"]])!)
        check(SCApi.playlistPath(ref) == "/playlists/123", "playlist: path of a user's playlist (\(SCApi.playlistPath(ref)))")
        ref = PlaylistRef(CatalogPlaylist(json: ["kind": "system-playlist", "urn": "soundcloud:system-playlists:mix:abc", "title": "m", "tracks": []])!)
        check(SCApi.playlistPath(ref) == "/system-playlists/soundcloud%3Asystem-playlists%3Amix%3Aabc", "playlist: path of a system playlist (\(SCApi.playlistPath(ref)))")

        // the player: the rest of a playlist that arrives later joins the queue and plays after the first track
        do {
            let short = toneFile(seconds: 1.0, name: "pl-short")
            defer { try? FileManager.default.removeItem(at: short) }
            var reported: [Int] = []
            let pb = NativePlayback(policy: RetryPolicy(delays: [0.01, 0.01, 0.01]), resolve: { _ in short }, report: { reported.append($0.id) })
            pb.setVolume(0)
            pb.append([track(nil, id: 9)])                                  // nothing is playing: ignored
            check(pb.queue.isEmpty, "playlist: append while idle is ignored")
            pb.start(track(nil, id: 1), in: [track(nil, id: 1)], shuffle: false)
            pb.append([track(nil, id: 1), track(nil, id: 2), track(nil, id: 3)])      // the first one is already there
            pump(10) { reported == [1, 2, 3] }
            check(reported == [1, 2, 3] && pb.queue.tracks.map(\.id) == [1, 2, 3], "playlist: the late rest plays after the first track (\(reported))")
            pb.deactivate()
        }
    }

    // MARK: Own player as a whole (stage M4)

    @MainActor private static func nativePlaybackCheck() {
        struct Boom: Error {}
        let short = toneFile(seconds: 1.2, name: "pb-short"), long = toneFile(seconds: 4.0, name: "pb-long")
        defer { try? FileManager.default.removeItem(at: short); try? FileManager.default.removeItem(at: long) }
        let a = track(nil, id: 1), b = track(nil, id: 2), c = track(nil, id: 3)
        let fast = RetryPolicy(delays: [0.01, 0.01, 0.01])

        // the answer of /tracks/{id}/related: full tracks are taken, a stub without title or id is not
        let rel: [String: Any] = ["collection": [["id": 11, "title": "x", "duration": 1000, "user": ["id": 5, "username": "u"]],
                                                  ["id": 12], ["title": "no id"], ["id": 13, "title": "y"]],
                                  "query_urn": "q", "variant": "v"]
        check(SCApi.parseRelated(rel).map(\.id) == [11, 13] && SCApi.parseRelated(nil).isEmpty && SCApi.parseRelated(["collection": []]).isEmpty,
              "related: parses full tracks, skips stubs, empty is empty")

        // two short tracks: A plays and is reported, B follows by itself and is reported, then it stops at the end
        do {
            var reported: [Int] = [], titles: [String] = [], fellBack: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { _ in short }, report: { reported.append($0.id) })
            pb.setVolume(0)
            pb.onState = { s in if titles.last != s.title { titles.append(s.title) } }
            pb.onFallback = { fellBack.append($0.id) }
            pb.start(a, in: [a, b], shuffle: false)
            check(pb.active && pb.state.title == "t1" && pb.state.canShuffle && !pb.state.canLike, "playback: shows track 1 at once")
            pump(12) { !pb.state.playing && titles.contains("t2") && reported.count == 2 }
            check(titles == ["t1", "t2"] && reported == [1, 2], "playback: B follows A, each reported once (\(titles), \(reported))")
            check(!pb.state.playing && pb.active && pb.state.title == "t2" && fellBack.isEmpty, "playback: stops on the last track (\(pb.state.playing))")
            pb.deactivate()
        }
        // the end of the queue goes on with "more": new tracks play, ones already in the queue are dropped
        do {
            var reported: [Int] = [], asked: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { _ in short }, report: { reported.append($0.id) },
                                    more: { last in asked.append(last.id); return [b, c] })
            pb.setVolume(0)
            pb.start(a, in: [a, b], shuffle: false)
            pump(14) { reported == [1, 2, 3] }
            check(reported == [1, 2, 3], "playback: after the queue the related track plays (\(reported))")
            check(asked.first == 2 && pb.queue.tracks.map(\.id) == [1, 2, 3], "playback: asked once for the last track, the duplicate was dropped (\(asked), \(pb.queue.tracks.map(\.id)))")
            pump(4) { pb.state.title == "t3" && !pb.state.playing && asked.count >= 2 }
            check(pb.state.title == "t3" && !pb.state.playing && pb.active, "playback: ends on the last related track when nothing new comes (\(pb.state.title))")
            check(asked == [2, 3], "playback: asked again only after track 3 (\(asked))")
            pb.deactivate()
        }
        // nothing new (empty answer): stops as before, asks once
        do {
            var asked = 0, fellBack: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { _ in short }, report: { _ in }, more: { _ in asked += 1; return [] })
            pb.setVolume(0)
            pb.onFallback = { fellBack.append($0.id) }
            pb.start(a, in: [a], shuffle: false)
            pump(8) { asked >= 1 && !pb.state.playing && pb.state.position > 1 }
            pump(1) { false }
            check(asked == 1 && pb.active && pb.state.title == "t1" && !pb.state.playing && fellBack.isEmpty, "playback: empty answer stops on the last track (asked \(asked))")
            pb.next()                                                  // Next at the end asks again; still nothing
            pump(1) { false }
            check(asked == 2 && !pb.state.skipping && pb.state.title == "t1", "playback: Next at the end asks again and shows no spinner after an empty answer (\(asked))")
            pb.deactivate()
        }
        // Next at the end of the queue brings the related tracks; a new list started while the answer is awaited wins
        do {
            var asked = 0
            let pb = NativePlayback(policy: fast, resolve: { _ in long }, report: { _ in },
                                    more: { _ in asked += 1; try? await Task.sleep(nanoseconds: 400_000_000); return [c] })
            pb.setVolume(0)
            pb.start(a, in: [a], shuffle: false)
            pb.next()
            pump(0.3) { asked == 1 }
            check(asked == 1 && pb.state.skipping && pb.state.title == "t1", "playback: Next at the end waits for the answer (skipping on)")
            pb.start(b, in: [b], shuffle: false)                       // the user picked something else meanwhile
            pump(1.2) { false }
            check(pb.state.title == "t2" && pb.queue.tracks.map(\.id) == [2], "playback: an answer that comes late is dropped (\(pb.state.title), \(pb.queue.tracks.map(\.id)))")
            pb.next()
            pump(2) { pb.state.title == "t3" }
            check(pb.state.title == "t3" && pb.queue.tracks.map(\.id) == [2, 3], "playback: Next at the end plays the related track (\(pb.state.title))")
            pb.deactivate()
        }
        // seek while waiting for the answer also cancels it
        do {
            let pb = NativePlayback(policy: fast, resolve: { _ in long }, report: { _ in },
                                    more: { _ in try? await Task.sleep(nanoseconds: 300_000_000); return [c] })
            pb.setVolume(0)
            pb.start(a, in: [a], shuffle: false)
            pump(6) { pb.state.playing && pb.state.duration > 3 }
            pb.next()
            pb.seek(toFraction: 0.25)
            pump(1) { false }
            check(pb.state.title == "t1" && pb.queue.tracks.map(\.id) == [1], "playback: seek cancels the pending continuation (\(pb.state.title))")
            pb.deactivate()
        }
        // next / previous / pause / seek / shuffle on a long track
        do {
            var reported: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { _ in long }, report: { reported.append($0.id) })
            pb.setVolume(0)
            pb.start(a, in: [a, b, c], shuffle: false)
            pump(6) { pb.state.playing && pb.state.duration > 3 && reported == [1] }
            check(reported == [1] && abs(pb.state.duration - 4.0) < 0.2, "playback: reported after start (\(reported), \(pb.state.duration) s)")
            pb.next()
            check(pb.state.title == "t2" && pb.state.skipping, "playback: next shows track 2 and the skipping flag")
            pump(6) { reported == [1, 2] && !pb.state.skipping }
            check(reported == [1, 2] && !pb.state.skipping, "playback: track 2 reported, skipping off (\(reported))")
            pb.previous()                                              // within 3 s: back to track 1
            check(pb.state.title == "t1", "playback: previous within 3 s goes back (\(pb.state.title))")
            pump(6) { reported.count == 3 && pb.state.playing }
            pb.pause()
            check(!pb.state.playing, "playback: pause")
            pb.seek(toFraction: 0.5)
            check(abs(pb.state.position - 2.0) < 0.3, "playback: seek to half (\(pb.state.position))")
            pb.toggle()
            check(pb.state.playing, "playback: toggle plays again")
            pb.setShuffle(true)
            check(pb.state.shuffle && pb.queue.shuffle && pb.state.title == "t1", "playback: shuffle on keeps the track")
            pb.deactivate()
            check(!pb.active && !pb.state.hasTrack, "playback: deactivate hands the bar back")
        }
        // a track the app cannot play goes to the site; one that is not in the list is added to it
        do {
            var fellBack: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { _ in throw Boom() }, report: { _ in })
            pb.setVolume(0)
            pb.onFallback = { fellBack.append($0.id) }
            pb.start(b, in: [a], shuffle: false)
            check(pb.queue.tracks.map(\.id) == [2, 1] && pb.state.title == "t2", "playback: the pressed track joins the list")
            pump(5) { !fellBack.isEmpty }
            check(fellBack == [2] && !pb.active, "playback: failure hands the track to the site (\(fellBack))")
        }
    }

    // MARK: Play queue (stage M3)

    private static func playQueueCheck() {
        let list = (1...6).map { track(nil, id: $0) }
        func ids(_ ts: [Track]) -> [Int] { ts.map(\.id) }

        // in order: start in the middle, walk to the end, the end stays put
        var q = PlayQueue(seed: 1)
        q.set(list, start: 3)
        check(q.current?.id == 3 && ids(q.upcoming) == [4, 5, 6], "queue: starts at 3")
        check(q.next()?.id == 4 && q.next()?.id == 5 && q.next()?.id == 6, "queue: walks forward")
        check(q.next() == nil && q.current?.id == 6 && !q.hasNext, "queue: the end stays on the last track")
        // previous: more than 3 s restarts, otherwise the track before, at the very start it restarts
        check(q.previous(position: 12) == .restart && q.current?.id == 6, "queue: previous after 12 s restarts")
        check(q.previous(position: 1) == .track(list[4]) && q.current?.id == 5, "queue: previous within 3 s goes back")
        q.set(list, start: 1)
        check(q.previous(position: 0.5) == .restart, "queue: previous at the start restarts")
        // start id not in the list: first track; the same track twice plays once; empty list
        q.set(list, start: 99)
        check(q.current?.id == 1, "queue: unknown start falls back to the first")
        q.set(list + [list[0], list[2]], start: 6)
        check(ids(q.tracks) == [1, 2, 3, 4, 5, 6], "queue: duplicates removed")
        var empty = PlayQueue(seed: 1); empty.set([])
        check(empty.current == nil && empty.next() == nil && empty.previous(position: 0) == .none && empty.isEmpty, "queue: empty")
        var one = PlayQueue(seed: 1); one.set([list[0]], shuffle: true)
        check(one.current?.id == 1 && one.next() == nil, "queue: one track")

        // append: new tracks go to the end, ones already in the queue (played or waiting) are dropped, order and place kept
        var ap = PlayQueue(seed: 1)
        ap.set(Array(list[0..<3]), start: 2)
        let more = [track(nil, id: 2), track(nil, id: 7), track(nil, id: 7), track(nil, id: 8)]
        check(ap.append(more) == 2 && ids(ap.tracks) == [1, 2, 3, 7, 8] && ap.current?.id == 2 && ids(ap.upcoming) == [3, 7, 8], "queue: append adds only new tracks at the end (\(ids(ap.tracks)))")
        check(ap.append(more) == 0 && ap.append([]) == 0 && ap.tracks.count == 5, "queue: appending the same again adds nothing")
        var done = PlayQueue(seed: 1); done.set([list[0]])
        check(done.next() == nil && done.append([list[1]]) == 1 && done.next()?.id == 2, "queue: append after the end makes a next track")
        var sa = PlayQueue(seed: 9)
        sa.set(list, start: 3, shuffle: true)
        var played2 = [sa.current!.id]
        _ = sa.append((10...19).map { track(nil, id: $0) })
        while let t = sa.next() { played2.append(t.id) }
        check(played2.count == 16 && Set(played2).count == 16 && Set(played2[0..<6]) == Set(1...6), "queue: shuffled append plays the old tracks first, each once (\(played2))")
        var off = PlayQueue(seed: 9)
        off.set(Array(list[0..<3]), start: 1, shuffle: true)
        off.append([track(nil, id: 20)])
        off.setShuffle(false)
        check(ids(off.tracks) == [1, 2, 3, 20] && ids(off.upcoming).last == 20, "queue: shuffle off keeps the appended track in order (\(ids(off.upcoming)))")

        // shuffle: the chosen track plays first, every track exactly once, previous retraces the steps
        var s = PlayQueue(seed: 7)
        s.set(list, start: 4, shuffle: true)
        check(s.shuffle && s.current?.id == 4, "queue: shuffle starts with the chosen track")
        var played = [s.current!.id]
        while let t = s.next() { played.append(t.id) }
        check(played.sorted() == [1, 2, 3, 4, 5, 6] && played.count == 6, "queue: shuffle plays each track once (\(played))")
        check(played != [4, 1, 2, 3, 5, 6] && played != [4, 5, 6, 3, 2, 1], "queue: shuffle mixes (\(played))")
        var back: [Int] = [s.current!.id]
        while case .track(let t) = s.previous(position: 0) { back.append(t.id) }
        check(back == played.reversed(), "queue: previous retraces the shuffle (\(back))")
        var s2 = PlayQueue(seed: 7)
        s2.set(list, start: 4, shuffle: true)
        var again = [s2.current!.id]
        while let t = s2.next() { again.append(t.id) }
        check(again == played, "queue: the same seed gives the same order")

        // shuffle switched on in the middle: the current track and what played stay, the rest is mixed
        var m = PlayQueue(seed: 3)
        m.set(list, start: 1)
        m.next(); m.next()                                   // now on 3
        m.setShuffle(true)
        check(m.current?.id == 3 && m.shuffle, "queue: shuffle on keeps the current track")
        var rest = ids(m.upcoming)
        check(rest.sorted() == [4, 5, 6], "queue: shuffle on mixes only what is left (\(rest))")
        check(m.previous(position: 0) == .track(list[1]), "queue: what played stays behind")
        _ = m.next()
        // and off again: natural order continues after the current track
        m.setShuffle(false)
        check(!m.shuffle && m.current?.id == 3 && ids(m.upcoming) == [4, 5, 6], "queue: shuffle off returns to the list order")
        rest = []
        // a click inside the same list
        check(m.jump(to: 6) && m.current?.id == 6 && !m.jump(to: 99), "queue: jump to a track in the list")
        // starting a new list with shuffle already on keeps it on
        m.setShuffle(true); m.set(list, start: 2)
        check(m.shuffle && m.current?.id == 2 && m.upcoming.count == 5, "queue: shuffle stays on for a new list")
    }

    // MARK: Stream choice (stage M2)

    private static func streamPickCheck() {
        func t(_ preset: String, _ proto: String, _ mime: String = "audio/mp4", snipped: Bool = false) -> Transcoding {
            Transcoding(url: "https://api-v2.soundcloud.com/media/soundcloud:tracks:1/\(preset)/stream/\(proto)", preset: preset, proto: proto, mime: mime, snipped: snipped)
        }
        // the formats seen on a real public track (stage M0): three full HLS streams, best first
        let real = [t("aac_96k", "hls"), t("abr_sq", "hls", "audio/mpegurl"), t("aac_160k", "hls")]
        check((try? StreamPick.choose(real))?.preset == "aac_160k", "stream: aac_160k wins among hls")
        check((try? StreamPick.choose([t("abr_sq", "hls", "audio/mpegurl"), t("aac_96k", "hls")]))?.preset == "aac_96k", "stream: aac_96k before abr_sq")
        check((try? StreamPick.choose(real + [t("mp3_1_0", "progressive", "audio/mpeg")]))?.proto == "progressive", "stream: a full progressive file wins")
        check((try? StreamPick.choose([t("mp3_1_0", "progressive", "audio/mpeg", snipped: true), t("aac_160k", "hls")]))?.preset == "aac_160k", "stream: a preview is skipped")
        check((try? StreamPick.choose([t("opus_0_0", "hls", "audio/ogg; codecs=\"opus\""), t("aac_96k", "hls")]))?.preset == "aac_96k", "stream: opus is skipped")
        func fails(_ list: [Transcoding]) -> StreamError? { do { _ = try StreamPick.choose(list) } catch { return error as? StreamError }; return nil }
        check(fails([]) == .noMedia, "stream: nothing listed")
        check(fails([t("mp3_1_0", "progressive", "audio/mpeg", snipped: true), t("aac_160k", "hls", snipped: true)]) == .previewOnly, "stream: only previews")
        check(fails([t("aac_160k", "encrypted-hls"), t("opus_0_0", "hls", "audio/ogg")]) == .noPlayableFormat, "stream: only formats the player cannot play")
        // parsing the track JSON like the API sends it
        let json: [String: Any] = ["media": ["transcodings": [
            ["url": "https://api-v2.soundcloud.com/media/x/stream/hls", "preset": "aac_160k", "snipped": false,
             "format": ["protocol": "hls", "mime_type": "audio/mp4; codecs=\"mp4a.40.2\""]],
            ["preset": "no-url"]]]]
        let parsed = StreamPick.transcodings(of: json)
        check(parsed.count == 1 && parsed[0].preset == "aac_160k" && parsed[0].proto == "hls" && !parsed[0].snipped, "stream: parses transcodings (\(parsed))")
        check(StreamPick.transcodings(of: [:]).isEmpty, "stream: no media")
        // the authorisation goes in as a query item, existing parameters stay
        check(StreamPick.requestURL(parsed[0], authorization: "a.b-c") == "https://api-v2.soundcloud.com/media/x/stream/hls?track_authorization=a.b-c", "stream: authorisation appended")
        var withQuery = parsed[0]; withQuery.url += "?x=1"
        check(StreamPick.requestURL(withQuery, authorization: "tok") == "https://api-v2.soundcloud.com/media/x/stream/hls?x=1&track_authorization=tok", "stream: authorisation after an existing query")
        check(StreamPick.requestURL(parsed[0], authorization: nil) == parsed[0].url && StreamPick.requestURL(parsed[0], authorization: "") == parsed[0].url, "stream: no authorisation, no change")
    }

    // MARK: Native player (stage M1)

    /// A quiet test tone as a WAV file: `seconds` long, 8 kHz, 16 bit, mono.
    private static func toneFile(seconds: Double, name: String) -> URL {
        let rate = 8000, n = Int(Double(rate) * seconds)
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(36 + n * 2); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(n * 2)
        for i in 0..<n { u16(Int(Int16(truncatingIfNeeded: Int(2000 * sin(Double(i) * 2 * .pi * 440 / Double(rate)))) ) & 0xFFFF) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sq-selftest-\(name).wav")
        try? d.write(to: url)
        return url
    }

    /// Runs the main loop until `done` or `timeout` seconds.
    @MainActor private static func pump(_ timeout: Double, until done: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    @MainActor private static func nativePlayerCheck() {
        struct Boom: Error {}
        let p = RetryPolicy()
        check(p.delay(before: 0) == 0 && p.delay(before: 1) == 0.3 && p.delay(before: 2) == 0.8 && p.delay(before: 3) == 2.0 && p.delay(before: 4) == nil, "retry ladder 0/0.3/0.8/2.0 then stop")
        let fast = RetryPolicy(delays: [0.01, 0.01, 0.01])
        let short = toneFile(seconds: 1.2, name: "short"), long = toneFile(seconds: 3.0, name: "long")
        defer { try? FileManager.default.removeItem(at: short); try? FileManager.default.removeItem(at: long) }

        // plays a file to its end, reports ticks and the duration
        do {
            let pl = NativePlayer(policy: fast); pl.setVolume(0)
            var seen: [NativePlayer.Status] = [], maxPos = 0.0
            pl.onEvent = { e in if seen.last != e.status { seen.append(e.status) }; maxPos = max(maxPos, e.position) }
            pl.load { short }
            pump(8) { pl.status == .ended }
            check(pl.status == .ended, "native: plays to the end (status \(pl.status))")
            check(seen.contains(.loading) && seen.contains(.playing), "native: loading then playing (\(seen))")
            check(abs(pl.duration - 1.2) < 0.15, "native: duration \(pl.duration)")
            check(maxPos > 0.4, "native: position ticks (max \(maxPos))")
            pl.stop()
        }
        // seek while paused really moves the playhead: 1 s is left after seeking to 2 s of 3
        do {
            let pl = NativePlayer(policy: fast); pl.setVolume(0)
            pl.load(autoplay: false) { long }
            pump(6) { pl.status == .paused }
            check(pl.status == .paused, "native: loads paused (\(pl.status))")
            pl.seek(to: 2.0)
            check(abs(pl.position - 2.0) < 0.01, "native: seek sets the position")
            let t0 = Date(); pl.play()
            pump(6) { pl.status == .ended }
            let took = Date().timeIntervalSince(t0)
            check(pl.status == .ended && took < 2.4, "native: seek skipped 2 s (ended in \(String(format: "%.1f", took)) s)")
            pl.stop()
        }
        // a failing source is retried and then plays
        do {
            let pl = NativePlayer(policy: fast); pl.setVolume(0)
            var calls = 0
            pl.load { calls += 1; if calls < 3 { throw Boom() }; return short }
            pump(8) { pl.status == .ended }
            check(calls == 3 && pl.status == .ended, "native: two failures then success (calls \(calls), \(pl.status))")
            pl.stop()
        }
        // a source that always fails: 4 tries, then `failed`
        do {
            let pl = NativePlayer(policy: fast)
            var calls = 0
            pl.load { calls += 1; throw Boom() }
            pump(5) { if case .failed = pl.status { return true }; return false }
            if case .failed = pl.status { check(calls == 4, "native: 4 tries before failing (\(calls))") } else { check(false, "native: never reached failed (\(pl.status))") }
        }
        // a late older load does not take over: A (3 s) is slow, B (1.2 s) is chosen right after
        do {
            let pl = NativePlayer(policy: fast); pl.setVolume(0)
            pl.load { try? await Task.sleep(nanoseconds: 400_000_000); return long }
            pl.load { short }
            pump(8) { pl.status == .ended }
            pump(1.2) { false }                                   // time for the older load to (wrongly) wake up
            check(pl.status == .ended && abs(pl.duration - 1.2) < 0.15, "native: the older load is dropped (\(pl.status), \(pl.duration) s)")
            pl.stop()
        }
    }

    @MainActor private static func coverSwitchCheck() {
        _ = NSApplication.shared
        let wasPreview = AppMode.preview
        AppMode.preview = true
        defer { AppMode.preview = wasPreview }
        func url(_ n: Int) -> URL { URL(string: "https://\(PreviewFixtures.host)/selftest/\(n).jpg")! }
        func centre(_ u: URL, switchFrom: URL? = nil) -> [Int] {
            let box = CoverProbeBox(); box.url = switchFrom ?? u
            let host = NSHostingView(rootView: CoverProbe(box: box))
            host.frame = NSRect(x: 0, y: 0, width: 40, height: 40)
            let w = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 40, height: 40),
                             styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = host
            w.orderFrontRegardless()
            defer { w.orderOut(nil); w.close() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            if switchFrom != nil { box.url = u; RunLoop.main.run(until: Date().addingTimeInterval(0.6)) }
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return [] }
            host.cacheDisplay(in: host.bounds, to: rep)
            guard let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return [] }
            return [c.redComponent, c.greenComponent, c.blueComponent].map { Int($0 * 255) }
        }
        func near(_ a: [Int], _ b: [Int]) -> Bool { a.count == 3 && b.count == 3 && zip(a, b).allSatisfy { abs($0 - $1) <= 6 } }
        // two made-up covers that look different in the middle
        let first = centre(url(1))
        var other: Int?
        for n in 2...8 where other == nil { if !near(first, centre(url(n))) { other = n } }
        guard let b = other else { check(false, "cover switch: no two distinct test covers (\(first))"); return }
        let fresh = centre(url(b)), switched = centre(url(b), switchFrom: url(1))
        check(near(fresh, switched), "cover switch: the same view shows the new cover (\(switched) vs \(fresh))")
    }
}

private final class CoverProbeBox: ObservableObject { @Published var url: URL? }

/// One cover whose address can change in place, shown in colour in every preset.
private struct CoverProbe: View {
    @ObservedObject var box: CoverProbeBox
    var body: some View {
        ArtworkView(url: box.url, radius: 0).frame(width: 40, height: 40)
            .environment(\.playingArtwork, box.url)
    }
}
