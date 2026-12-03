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
