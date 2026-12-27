import AppKit
import SwiftUI
import WebKit

/// Set when the app only renders previews: models skip the network and the saved copies,
/// settings are not written.
enum AppMode {
    nonisolated(unsafe) static var preview = false
    /// Picture renders draw the background as one still frame (layer animations cannot be captured).
    nonisolated(unsafe) static var stillBackdrop = false
    /// SQ_PREVIEW_LIT=2: the bone or finger under the pointer in a preview picture.
    static var previewLit: Int? { preview ? ProcessInfo.processInfo.environment["SQ_PREVIEW_LIT"].flatMap(Int.init) : nil }
    /// Today, or the day a preview picture is made for (SQ_PREVIEW_DATE=2027-07-01).
    static var now: Date {
        guard preview, let s = ProcessInfo.processInfo.environment["SQ_PREVIEW_DATE"] else { return Date() }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.date(from: s) ?? Date()
    }
}

/// Made-up data for preview renders. No real user, artist or track: names are invented,
/// covers and waveforms are drawn locally.
enum PreviewFixtures {
    static let host = "preview.soundquar.local"

    private static func url(_ path: String) -> String { "https://\(host)/\(path)" }

    private static let artists: [(id: Int, name: String)] = [
        (101, "Пепел Собора"), (102, "Nocturne Vale"), (103, "Мятный Призрак"), (104, "Velvet Crypt"),
        (105, "Лунная Моль"), (106, "Saint Static"), (107, "Кукла в Тумане"), (108, "Ghostberry"),
    ]
    private static let genres = ["Hip-hop & Rap", "Drum & Bass", "Dark Ambient", "Phonk", "Witch House", "Hip-hop & Rap", "Drum & Bass", ""]
    private static let titles = [
        "Колокола под водой", "Black Lace Hymn", "Свеча на подоконнике", "Graveyard Lullaby", "Сладкий яд",
        "Midnight Mass", "Шёпот витража", "Pastel Coffin", "Розы и ржавчина", "Bat Wings at Dawn",
        "Призрачный трамвай", "Holy Static", "Кружевной туман", "Sugar Skull Waltz", "Последний псалом",
        "Moonlit Choir", "Пыль на органе", "Cute but Cursed", "Тихий склеп", "Velvet Requiem",
    ]

    /// SQ_PREVIEW_CASE=hard (long, Japanese and empty titles, no pictures) | empty (nothing saved yet) | one (a single genre).
    private static let special = AppMode.preview ? ProcessInfo.processInfo.environment["SQ_PREVIEW_CASE"] : nil
    private static let hardTitles = ["A very long title of a very long song that never ends (feat. Somebody Else) [Extended Mix]", "夜に駆ける", "", "Love 🖤",
                                     "Supercalifragilisticexpialidociousandsomemoreletters", "ВСЁ ЗАГЛАВНЫМИ, И ДЛИННО: КОЛОКОЛА ПОД ВОДОЙ, ЧАСТЬ ВТОРАЯ", "x"]

    static func track(_ i: Int, daysAgo: Double = 0, plays: Int? = nil) -> Track {
        if special == "hard" {
            let bare = i % 3 == 1
            return Track(json: ["id": 9000 + i, "title": hardTitles[i % hardTitles.count], "genre": i % 2 == 0 ? "Folk & Singer-Songwriter & Something Else" : "ダンス",
                                "duration": [3_000, 7_200_000, 180_000, 42_000][i % 4], "artwork_url": bare ? NSNull() : url("art/\(i % 12).jpg") as Any, "permalink_url": url("t/\(i)"),
                                "playback_count": [0, 12_345_678, 999][i % 3], "created_at": "2026-12-01T00:00:00Z",
                                "user": ["id": 101 + i % 8, "username": i % 4 == 2 ? "宇多田ヒカル & The Orchestra of Very Long Names" : "x", "avatar_url": bare ? NSNull() : url("avatar/1.jpg") as Any]] as [String: Any])!
        }
        let a = artists[i % artists.count]
        let created = Date().addingTimeInterval(-daysAgo * 86_400)
        let json: [String: Any] = [
            "id": 9000 + i,
            "title": titles[i % titles.count],
            "genre": special == "one" ? "Phonk" : genres[i % genres.count],
            "duration": 150_000 + (i * 17_000) % 120_000,
            "artwork_url": url("art/\(i % 12).jpg"),
            "permalink_url": url("t/\(i)"),
            "playback_count": plays ?? (1_200 + i * 7_919 % 480_000),
            "user": ["id": a.id, "username": a.name, "avatar_url": url("avatar/\(a.id).jpg")],
            "created_at": ISO8601DateFormatter().string(from: created),
            "waveform_url": url("wave/\(i).json"),
        ]
        return Track(json: json)!
    }

    static func playlist(_ i: Int, title: String, album: Bool = false, owner: String = "Пепел Собора") -> PlaylistItem {
        let title = special == "hard" ? hardTitles[(i + 3) % hardTitles.count] : title
        return PlaylistItem(libraryItem: ["playlist": [
            "id": 7000 + i, "title": title, "track_count": 8 + i * 3, "artwork_url": url("art/\((i + 5) % 12).jpg"),
            "permalink_url": url("p/\(i)"), "is_album": album, "public": i % 3 != 0,
            "user": ["id": 101, "username": owner],
        ] as [String: Any]])!
    }

    /// The playlist page: a made-up playlist; SQ_PREVIEW_PLAYLIST_COUNT makes it longer (scroll bench).
    static var playlistRef: PlaylistRef {
        var r = PlaylistRef(playlist(4, title: "Requiem Mix", owner: "Velvet Crypt"))
        r.likes = 1_340
        r.trackCount = playlistTracks.count
        return r
    }
    static var playlistTracks: [Track] {
        let n = ProcessInfo.processInfo.environment["SQ_PREVIEW_PLAYLIST_COUNT"].flatMap(Int.init) ?? 24
        return (0..<max(n, 1)).map { track($0, daysAgo: Double($0)) }
    }

    static func catalogPlaylist(_ i: Int, title: String, system: Bool = false, genre: String? = nil, tracks: Int = 20) -> CatalogPlaylist {
        var json: [String: Any] = [
            "title": title, "artwork_url": url("art/\((i + 3) % 12).jpg"), "permalink_url": url("c/\(i)"),
            "track_count": tracks, "likes_count": 40 + i * 13,
            "tracks": (0..<tracks).map { ["id": 9000 + ($0 + i) % 20] },
        ]
        if system {
            json["kind"] = "system-playlist"
            json["urn"] = genre != nil ? "soundcloud:system-playlists:trending-by-genre:\(i)" : "soundcloud:system-playlists:your-moods:\(i)"
            json["short_title"] = genre ?? ""
            json["short_description"] = genre == nil ? "Подобрано для вас" : "Тренды жанра"
        } else {
            json["kind"] = "playlist"; json["id"] = 6000 + i
            json["user"] = ["username": "Nocturne Vale"]
        }
        return CatalogPlaylist(json: json)!
    }

    static var library: LibraryModel.Snapshot {
        if special == "empty" {
            return LibraryModel.Snapshot(profile: UserProfile(id: 1, username: "Полуночник", avatarURL: nil), fingerprint: GenreStats.fingerprint(tracks: []), recent: [], liked: [], likedPool: [],
                                         month: LibraryModel.MonthStats(), ownPlaylists: [], likedPlaylists: [], likedAlbums: [], artists: [], fresh: [], likedCount: 0, historyCount: 0,
                                         topArtists: [], history: [])
        }
        let recent = (0..<12).map { track($0, daysAgo: Double($0) * 0.3) }
        let liked = (4..<20).map { track($0, daysAgo: Double($0) * 3) }
        let fresh = (0..<8).map { track($0 + 10, daysAgo: Double($0) * 2 + 0.5) }
        let all = recent + liked
        var month = LibraryModel.MonthStats()
        month.plays = 86; month.minutes = 274; month.topArtist = "Пепел Собора"; month.spanDays = 9
        month.perDay = (0..<30).map { $0 < 21 ? 0 : [3, 9, 14, 6, 11, 4, 16, 12, 11][$0 - 21] }
        let history = (0..<24).map { HistoryEntry(track: track($0), playedAt: Date().addingTimeInterval(-Double($0) * 5_400)) }
        return LibraryModel.Snapshot(
            profile: UserProfile(id: 1, username: "Полуночник", avatarURL: URL(string: url("avatar/1.jpg"))),
            fingerprint: GenreStats.fingerprint(tracks: all),
            recent: recent, liked: liked, likedPool: liked, month: month,
            ownPlaylists: [playlist(1, title: "Ночная служба"), playlist(2, title: "Для склепа"), playlist(3, title: "Pastel Goth")],
            likedPlaylists: [playlist(4, title: "Requiem Mix", owner: "Velvet Crypt"), playlist(5, title: "Милые кошмары", owner: "Ghostberry")],
            likedAlbums: [playlist(6, title: "Собор из пепла", album: true), playlist(7, title: "Candy Graves", album: true, owner: "Ghostberry")],
            artists: artists.map { Artist(json: ["id": $0.id, "username": $0.name, "avatar_url": url("avatar/\($0.id).jpg"),
                                                 "followers_count": 1_000 + $0.id * 977])! },
            fresh: fresh, likedCount: liked.count, historyCount: 86,
            topArtists: FavoriteArtist.top(from: all, limit: 8), history: history)
    }

    static var catalog: CatalogModel.Snapshot {
        let lib = library
        let names = ["Hip Hop", "Drum & Bass", "Ambient", "Electronic", "Trap", "House", "All Genres", "R&B", "Pop", "Dubstep", "Downtempo", "Techno",
                     "Classical", "Country", "Danceable", "Deep House", "Disco", "Folk & Singer-Songwriter", "Indie", "Jazz & Blues", "Latin", "Metal", "Piano", "Reggae", "Rock", "Soundtrack", "Trance", "Triphop", "World", "Dancehall"]
        let count = ProcessInfo.processInfo.environment["SQ_PREVIEW_CHARTS"].flatMap(Int.init) ?? 6
        let charts = names.prefix(count).enumerated()
            .map { catalogPlaylist(20 + $0.offset, title: "Тренды: \($0.element)", system: true, genre: $0.element, tracks: 30) }
        let curated = CatalogSection(id: "curated", title: "Curated by SoundCloud", description: "",
                                     items: (0..<6).map { catalogPlaylist($0, title: ["Полночь", "Hex & Lace", "Тёмный сироп", "Crypt Pop", "Колыбельные", "Neon Grave"][$0]) })
        let mixes = CatalogSection(id: "mixes", title: "Made for you", description: "",
                                   items: [catalogPlaylist(40, title: "Your Mix 1", system: true), catalogPlaylist(41, title: "Your Mix 2", system: true)])
        let taste = (lib.fingerprint?.shares.filter { !$0.isOther }.prefix(2) ?? []).enumerated().map { i, g in
            CatalogModel.TasteRow(genre: g, chart: charts.isEmpty ? catalogPlaylist(20, title: "Тренды", system: true, genre: "Hip Hop") : charts[i], related: false, tracks: (0..<8).map { track($0 + i * 5) })
        }
        return CatalogModel.Snapshot(sections: [mixes, curated], charts: charts, showcase: curated.items.first,
                                     taste: taste, skippedGenres: ["Witch House"])
    }

    static var home: HomeModel.Snapshot {
        var fresh: [Int: Track] = [:]
        for (i, a) in artists.enumerated() { fresh[a.id] = track(i, daysAgo: Double(i)) }
        return HomeModel.Snapshot(
            mix: catalogPlaylist(40, title: "Your Mix 1", system: true), mixTracks: (0..<20).map { track($0) },
            secondMix: catalogPlaylist(41, title: "Your Mix 2", system: true), secondMixTracks: (5..<15).map { track($0) },
            favoriteFresh: fresh, deeper: (0..<10).map { track($0 + 3, plays: 900 + $0 * 3_100) })
    }

    /// SQ_PREVIEW_TRACK=1 plays another of the made-up tracks (with SQ_PREVIEW_CASE=hard the first one has no pictures).
    private static let first = AppMode.preview ? ProcessInfo.processInfo.environment["SQ_PREVIEW_TRACK"].flatMap(Int.init) ?? 0 : 0
    static var playing: TrackState {
        let t = track(first)
        return TrackState(title: t.title, artist: t.artist, artworkURL: t.artworkURL, trackURL: t.permalinkURL,
                          duration: t.durationMs / 1000, position: 64, playing: true, liked: true, canLike: true,
                          shuffle: true, canShuffle: true, repeatMode: .all)
    }

    /// The queue screen: two tracks put in by hand, the rest of the list, then similar tracks.
    static var queue: (current: QueueEntry, upcoming: [QueueEntry]) {
        var n = 0
        func e(_ i: Int, _ s: QueueEntry.Source, queued: Bool = false) -> QueueEntry {
            n += 1
            return QueueEntry(id: n, track: track(i), source: s, queued: queued)
        }
        let cur = e(first, .list)
        let up = [e(7, .other, queued: true), e(3, .list, queued: true)] + (1...6).filter { $0 != 3 }.map { e($0, .list) }
            + (12...14).map { e($0, .related) }
        return (cur, up)
    }

    /// Words for the big screen, written for the preview (no real song).
    static let notes = """
    Что нового в 0.17.0:
    • Эквалайзер: десять ползунков, девять готовых наборов и свои. Кнопка у громкости или ⇧⌘E.
    • Большой экран «Сейчас играет»: слова песни едут вместе со звуком.
    • Карточка о новой версии, чтобы не искать её самим.
    """
    static let words: [LyricLine] = [
        (13.6, "Последний поезд ушёл без меня"),
        (17.7, "и унёс в вагоне чужое тепло."),
        (21.9, "На табло до утра не менялось ни дня,"),
        (26.0, "и часы занесло, и перрон замело."),
        (30.2, "Взять в автомате остывший чай,"),
        (34.1, "погреть о картонный стакан ладонь"),
        (38.3, "и слушать, как где-то стучит трамвай,"),
        (42.4, "и в чьём-то окне не погашен огонь."),
        (47.6, "Снег на проводах"),
        (50.8, "держится едва."),
        (54.0, "В телефоне шёпот,"),
        (57.0, "но не разобрать слова."),
        (61.4, "Снег на проводах,"),
        (64.6, "белая строка."),
        (68.0, "Кто бы ни был, говори,"),
        (71.6, "говори, пока не растает."),
        (92.6, "Дворник греет ладони о край фонаря,"),
        (96.8, "у него на лопате лежит полстраны."),
        (101.0, "Говорит, что не стоило ждать января,"),
        (105.2, "если окна и так до рассвета темны."),
        (109.4, "Я киваю и мимо замёрзших путей"),
        (113.6, "ухожу, под ногами хрустит билет,"),
        (117.8, "и на каждом столбе, будто список гостей,"),
        (122.0, "снег записывал тех, кого с вечера нет."),
        (126.4, "Снег на проводах"),
        (129.6, "держится едва."),
        (132.8, "В телефоне шёпот,"),
        (135.8, "но не разобрать слова."),
        (140.2, "Снег на проводах,"),
        (143.4, "белая строка."),
    ].map { LyricLine(t: $0.0, text: $0.1) }

    // MARK: Drawn assets

    private static var covers: [URL: NSImage] = [:]

    /// A made-up cover: a soft two-colour gradient with a few shapes, the same for the same address.
    static func cover(_ url: URL) -> NSImage {
        if let c = covers[url] { return c }
        var rng = SeededRandom(seed: stableHash(url.path) | 1)
        let palette: [NSColor] = [.systemPurple, .systemPink, .systemRed, .systemIndigo, .systemTeal, .systemOrange, .systemBrown, .systemMint]
        let a = palette[Int(rng.next() % UInt64(palette.count))], b = palette[Int(rng.next() % UInt64(palette.count))]
        let size = NSSize(width: 300, height: 300)
        let img = NSImage(size: size, flipped: false) { r in
            NSGradient(starting: a.blended(withFraction: 0.45, of: .black)!, ending: b.blended(withFraction: 0.2, of: .black)!)?
                .draw(in: r, angle: Double(rng.next() % 360))
            for _ in 0..<5 {
                let d = CGFloat(40 + rng.next() % 140)
                let p = NSPoint(x: CGFloat(rng.next() % 300) - d / 2, y: CGFloat(rng.next() % 300) - d / 2)
                NSColor.white.withAlphaComponent(0.08 + CGFloat(rng.next() % 10) / 100).setFill()
                NSBezierPath(ovalIn: NSRect(origin: p, size: NSSize(width: d, height: d))).fill()
            }
            return true
        }
        covers[url] = img
        return img
    }

    /// A made-up waveform with the rough shape of a song (quiet intro, louder middle).
    static func waveform(seed: String, bars: Int) -> [Double] {
        var rng = SeededRandom(seed: stableHash(seed) | 1)
        return (0..<bars).map { i in
            let x = Double(i) / Double(max(1, bars - 1))
            let shape = 0.35 + 0.5 * sin(.pi * x) * (x < 0.12 ? x / 0.12 : 1)
            return min(1, max(0.08, shape + Double(rng.next() % 30) / 100 - 0.15))
        }
    }
}

/// FNV-1a: the same number for the same text in every run (Swift's hashValue changes per run).
func stableHash(_ s: String) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
    return h
}

/// Small deterministic random numbers (xorshift), so previews look the same on every run.
struct SeededRandom {
    private var s: UInt64
    init(seed: UInt64) { s = seed }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
}

/// `SoundQuar --render-previews <folder>`: draws every native page in every preset, on made-up data,
/// into PNG files. Nothing is loaded from the network or the user's saved data, nothing is saved.
@MainActor
enum PreviewRenderer {
    static let pages: [(name: String, page: NavigationModel.Page)] = [
        ("home", .home), ("library", .library), ("catalog", .catalog), ("history", .history), ("settings", .settings), ("playlist", .playlist),
    ]

    static func run(outDir: String, presets: [DesignPreset] = DesignPreset.allCases) -> Int32 {
        AppMode.preview = true
        AppMode.stillBackdrop = true
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let dir = URL(fileURLWithPath: outDir, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var failures = 0
        // A sheet with the gothic ornaments, to check their shapes.
        let keep = SQDesign.preset
        SQDesign.preset = .gothic                       // the sheet shows gothic covers too
        defer { SQDesign.preset = keep }
        let sheet = ImageRenderer(content: OrnamentSheet()
            .environment(\.playingArtwork, URL(string: "https://\(PreviewFixtures.host)/art/0.jpg")))
        sheet.scale = 2
        if let img = sheet.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("gothic-ornaments.png"))
        }
        if ProcessInfo.processInfo.environment["SQ_SHEET_ONLY"] != nil { return 0 }
        for preset in presets {
            let onlyPages = ProcessInfo.processInfo.environment["SQ_PREVIEW_PAGES"]?.split(separator: ",").map(String.init)
            for p in pages where onlyPages == nil || onlyPages!.contains(p.name) {
                // SQ_PREVIEW_SIZE=860x560 draws only this window size
                let one = ProcessInfo.processInfo.environment["SQ_PREVIEW_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? []
                let sizes = one.count == 2 ? [("-\(Int(one[0]))x\(Int(one[1]))", NSSize(width: one[0], height: one[1]))] : [("", NSSize(width: 1440, height: 900)), ("-full", NSSize(width: 1440, height: 2600))]
                for (suffix, size) in sizes {
                    let file = dir.appendingPathComponent("\(preset.rawValue)-\(p.name)\(suffix).png")
                    if render(preset: preset, page: p.page, size: size, to: file) { print("wrote", file.path) }
                    else { print("FAILED", file.path); failures += 1 }
                }
            }
            // the player card (its blur cannot be captured), the small window, the player bar in the narrowest window, and the
            // queue screen (also in the narrowest window)
            for name in ["card", "mini", "narrow", "queue", "queue-narrow", "draft", "eq", "eq-own", "eq-narrow", "update", "update-narrow"] + (preset.plain ? nowPictures : []) where onlyPages == nil || onlyPages!.contains(name) || onlyPages!.contains("now*") && name.hasPrefix("now") {
                let odd = ProcessInfo.processInfo.environment["SQ_PREVIEW_SIZE"].map { "-" + $0 } ?? ""
                let file = dir.appendingPathComponent("\(preset.rawValue)-\(name)\(name.hasPrefix("now") ? odd : "").png")
                if renderMini(preset: preset, name, to: file) { print("wrote", file.path) }
                else { print("FAILED", file.path); failures += 1 }
            }
        }
        return failures == 0 ? 0 : 1
    }

    private static func renderMini(preset: DesignPreset, _ name: String, to file: URL) -> Bool {
        theme.preset = preset
        motion.level = .full
        if name == "mini" {
            let player = NowPlayingBridge(); player.showPreview(PreviewFixtures.playing)
            player.sleep.start(.minutes(45))
            defer { player.sleep.cancel() }
            ambience.update(PreviewFixtures.playing)
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: MiniPlayer.size),
                             styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.isOpaque = false; w.backgroundColor = .clear
            w.contentView = NSHostingView(rootView: MiniPlayerWindowView(player: player, theme: theme, ambience: ambience, mini: MiniPlayer()))
            w.orderFrontRegardless()
            defer { w.orderOut(nil); w.close() }
            return capture(w.contentView!, to: file)
        }
        if nowPictures.contains(name) {
            let s = ProcessInfo.processInfo.environment["SQ_PREVIEW_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? []
            let (window, host, player, _) = makeWindow(page: .home, size: s.count == 2 ? NSSize(width: s[0], height: s[1]) : NSSize(width: 1180, height: 780), big: name)
            defer { window.orderOut(nil); window.close() }
            return withExtendedLifetime(player) { capture(host, to: file) }
        }
        let narrow = name == "narrow" || name == "queue-narrow" || name == "eq-narrow" || name == "update-narrow"
        let (window, host, player, _) = makeWindow(page: name == "draft" ? .library : .home, size: narrow ? NSSize(width: 860, height: 560) : NSSize(width: 1200, height: 800),
                                                   cardOpen: name == "card", queueOpen: name.hasPrefix("queue"), draftOpen: name == "draft", update: name.hasPrefix("update"))
        if name.hasPrefix("eq") {
            player.equalizer.change { s in
                s.choose("trap")
                if name == "eq" { return }
                s.move(3, to: 3); s.move(8, to: -4); s.save(as: "Мой бас", id: "a"); s.save(as: "Вечером в наушниках", id: "b"); s.move(1, to: 11)
            }
            if name == "eq-narrow" { player.equalizer.change { $0.choose("a") } }
            player.toggleEqualizer()
        }
        player.sleep.start(.minutes(45))
        defer { player.sleep.cancel(); window.orderOut(nil); window.close() }
        return capture(host, to: file)
    }

    /// Covers are prepared away from the main thread: the picture waits for the last one (at most 12 s).
    private static func settle() {
        let end = Date().addingTimeInterval(12)
        repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) } while ImageCache.shared.busy && Date() < end
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    private static func capture(_ view: NSView, to file: URL) -> Bool {
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        settle()
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: file)) != nil
    }

    static let theme = ThemeManager()
    private static let webView = WKWebView(frame: .zero)
    static let motion = MotionGate()
    static let ambience = Ambience()
    static let pulse = PulseClock()

    /// `--bench-effects`: CPU use of the Home page (with its live background) for every preset and level,
    /// measured over a few seconds in an off-screen window, on made-up data.
    static func bench(seconds: Double = 8) -> Int32 {
        AppMode.preview = true
        XRayView.unseen = true
        NSApplication.shared.setActivationPolicy(.accessory)
        if ProcessInfo.processInfo.environment["SQ_BENCH_NOPULSE"] == nil { pulse.start(motion: motion, ambience: ambience) }
        func cpu() -> Double {
            var u = rusage(); getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        let only = ProcessInfo.processInfo.environment["SQ_BENCH_PRESET"].flatMap(DesignPreset.init(rawValue:))
        for preset in DesignPreset.allCases where only == nil || only == preset {
            let onlyLevel = ProcessInfo.processInfo.environment["SQ_BENCH_LEVEL"].flatMap(EffectsLevel.init(rawValue:))
            for level in EffectsLevel.allCases where onlyLevel == nil || onlyLevel == level {
                theme.preset = preset
                motion.level = level
                let (window, _, _, _) = makeWindow(page: .home, size: NSSize(width: 1440, height: 900))
                RunLoop.main.run(until: Date().addingTimeInterval(1.5))          // settle
                let c0 = cpu(), t0 = Date()
                RunLoop.main.run(until: Date().addingTimeInterval(seconds))
                let pct = (cpu() - c0) / Date().timeIntervalSince(t0) * 100
                print(String(format: "%@ %@: %.1f%% CPU", preset.rawValue, level.rawValue, pct))
                window.orderOut(nil); window.contentView = nil; window.close()   // nothing keeps running into the next measurement
            }
        }
        return 0
    }

    /// Pictures of the big screen (the plain themes only).
    static let nowPictures = ["now", "now-sound", "now-queue", "now-ask", "now-loose"]
    /// The big screen of the last window made (benches and checks).
    private(set) static var lastNow: NowScreen?
    static func makeWindow(page: NavigationModel.Page, size: NSSize, onScreen: Bool = false, cardOpen: Bool = false, queueOpen: Bool = false, draftOpen: Bool = false, big: String? = nil, update: Bool = false)
        -> (NSWindow, NSHostingView<RootView>, NowPlayingBridge, NavigationModel) {
        let nav = NavigationModel()
        nav.page = page
        let api = SCApi()
        let library = LibraryModel(api: api); library.showPreview(PreviewFixtures.library)
        let catalog = CatalogModel(api: api); catalog.showPreview(PreviewFixtures.catalog)
        // SQ_PREVIEW_SEARCH=tracks|playlists|users|empty|loading draws the search instead of the Catalog (SQ_PREVIEW_QUERY: the words)
        switch ProcessInfo.processInfo.environment["SQ_PREVIEW_SEARCH"] {
        case "tracks": catalog.showPreview(results: .tracks((0..<14).map { PreviewFixtures.track($0) }))
        case "playlists": catalog.showPreview(results: .playlists((0..<9).map { PreviewFixtures.catalogPlaylist($0, title: ["Полночь", "Hex & Lace", "Тёмный сироп"][$0 % 3]) }))
        case "users": catalog.showPreview(results: .users(PreviewFixtures.library.artists))
        case "empty": catalog.showPreview(results: .tracks([]))
        case "loading": catalog.showPreview(results: .loading)
        default: break
        }
        let home = HomeModel(api: api, catalog: catalog); home.showPreview(PreviewFixtures.home)
        let playlist = PlaylistModel(api: api); playlist.showForPreview(PreviewFixtures.playlistRef, tracks: PreviewFixtures.playlistTracks)
        nav.playlists = playlist
        let player = NowPlayingBridge(); player.showPreview(PreviewFixtures.playing)
        let book = PlaylistBook(api: api, library: library, page: playlist, player: player)
        player.trackActions.playlists = book
        if draftOpen { book.draft = .init(track: PreviewFixtures.track(3), title: "Ночная дорога") }
        if cardOpen || draftOpen || page == .home {      // the "+" of the player needs a playing track
            player.queue.showPreview(current: PreviewFixtures.queue.current, upcoming: [], repeatMode: .off)
        }
        if queueOpen {                                   // open before the window is made: no appearing animation in the picture
            let q = PreviewFixtures.queue
            player.queue.showPreview(current: q.current, upcoming: q.upcoming, repeatMode: .off)
            player.showQueueForPreview()
        }
        ambience.waveformFor = { _ in URL(string: "https://\(PreviewFixtures.host)/wave/0.json") }
        ambience.update(PreviewFixtures.playing)
        let mini = MiniPlayer(), now = NowScreen(lyrics: LyricsModel(load: { nil }, save: { _ in }))        // asks nobody for words
        if big != nil { player.queue.showPreview(current: PreviewFixtures.queue.current, upcoming: PreviewFixtures.queue.upcoming, repeatMode: .off) }
        now.attach(player: player, mini: mini)
        lastNow = now
        if let big {
            var s = PreviewFixtures.playing
            if let at = ProcessInfo.processInfo.environment["SQ_PREVIEW_AT"].flatMap(Double.init) { s.position = at; player.showPreview(s) }
            let words = PreviewFixtures.words
            now.showForPreview(big == "now-ask" ? .undecided : big == "now-sound" || big == "now-none" ? .none : big == "now-loose" ? .ready(.loose(words.map(\.text))) : .ready(.timed(words)),
                               tab: big == "now-queue" ? .queue : .words)
        }
        let updates = UpdateController(current: AppVersion("0.9.0"), key: nil, fetch: { Data() })
        // SQ_PREVIEW_UPDATE=1 draws the "update available" button in the top bar
        if update || ProcessInfo.processInfo.environment["SQ_PREVIEW_UPDATE"] == "1", let v = AppVersion("0.17.0") {
            updates.showPreview(UpdateOffer(version: v, notes: PreviewFixtures.notes, url: URL(string: "https://github.com/x")!,
                                            sha256: String(repeating: "0", count: 64), size: 1, signature: Data(count: 64)))
        }
        // SQ_PREVIEW_ACCESS=helped|nothing|… (SQ_PREVIEW_ACCESS_MODE=always|off) draws that state in Settings
        let access = SiteAccess(load: { nil }, save: { _ in }, systemProxy: { false }, logFile: nil), env = ProcessInfo.processInfo.environment
        access.showPreview(.init(mode: env["SQ_PREVIEW_ACCESS_MODE"].flatMap(SiteAccess.Mode.init(rawValue:)) ?? .auto,
                                 state: env["SQ_PREVIEW_ACCESS"].flatMap(SiteAccess.State.init(rawValue:)) ?? .open, covers: env["SQ_PREVIEW_ACCESS_COVERS"] != "0"))
        let root = RootView(nav: nav, theme: theme, webView: webView, api: api, library: library,
                            catalog: catalog, home: home, playlist: playlist, player: player, presence: player.presence, mini: mini, now: now, under: now.under, updates: updates, access: access, motion: motion, ambience: ambience, pulse: pulse,
                            onDiscordChange: {}, onDebugChange: {})
        let origin = onScreen ? NSPoint(x: 40, y: 40) : NSPoint(x: -30_000, y: -30_000)
        let window = NSWindow(contentRect: NSRect(origin: origin, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFrontRegardless()
        if cardOpen {
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))       // the page first, then its blurred picture
            mini.snapshot = { done in WindowSnapshot.take(host, site: nil, done: done) }
            mini.openCard()
        }
        return (window, host, player, nav)
    }

    private static func render(preset: DesignPreset, page: NavigationModel.Page, size: NSSize, to file: URL) -> Bool {
        theme.preset = preset
        motion.level = .full
        let (window, host, _, _) = makeWindow(page: page, size: size)
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))   // layout, onAppear, waveform tasks
        host.layoutSubtreeIfNeeded()
        settle()

        defer { window.orderOut(nil); window.close() }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: file)) != nil
    }
}

/// All gothic ornaments on one black sheet (preview only).
struct OrnamentSheet: View {
    var body: some View {
        let c = Color(white: 0.9)
        VStack(spacing: 30) {
            HStack(spacing: 40) {
                SigilOrnament().fill(c).frame(width: 260, height: 150)
                CornerThorns().fill(Color(white: 0.2)).overlay(CornerThorns().stroke(c, lineWidth: 0.8)).frame(width: 180, height: 180)
                SigilOrnament().fill(c).frame(width: 120, height: 70)
            }
            HStack(spacing: 40) {
                IronCross().fill(c).frame(width: 140, height: 140)
                FleuryCross().fill(c).frame(width: 140, height: 140)
                RazorCross().fill(c, style: FillStyle(eoFill: true)).frame(width: 100, height: 150)
                SpikySkull().fill(c, style: FillStyle(eoFill: true)).frame(width: 150, height: 150)
            }
            Text("Home · Library · Catalog · History · Settings").font(.custom("UnifrakturMaguntia", size: 44)).foregroundStyle(c)
            HStack(spacing: 20) {
                ForEach(0..<4, id: \.self) { i in
                    ArtworkView(url: URL(string: "https://\(PreviewFixtures.host)/art/\(i).jpg"), radius: 2).frame(width: 120, height: 120)
                }
                Text("← первая играет (в цвете),\nостальные чёрно-белые").font(.custom("Menlo", size: 12)).foregroundStyle(Color(white: 0.7))
            }
            Text("ЖАНР ............. DRUM & BASS").font(.custom("Menlo", size: 14)).foregroundStyle(Color(white: 0.7))
        }
        .padding(40)
        .background(Color.black)
    }
}
