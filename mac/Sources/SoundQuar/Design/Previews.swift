import AppKit
import SwiftUI
import WebKit

/// Set when the app only renders previews: models skip the network and the saved copies,
/// settings are not written.
enum AppMode {
    nonisolated(unsafe) static var preview = false
    /// Picture renders draw the background as one still frame (layer animations cannot be captured).
    nonisolated(unsafe) static var stillBackdrop = false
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

    static func track(_ i: Int, daysAgo: Double = 0, plays: Int? = nil) -> Track {
        let a = artists[i % artists.count]
        let created = Date().addingTimeInterval(-daysAgo * 86_400)
        let json: [String: Any] = [
            "id": 9000 + i,
            "title": titles[i % titles.count],
            "genre": genres[i % genres.count],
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
        PlaylistItem(libraryItem: ["playlist": [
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
        let charts = ["Hip Hop", "Drum & Bass", "Ambient", "Electronic", "Trap", "House"].enumerated()
            .map { catalogPlaylist(20 + $0.offset, title: "Тренды: \($0.element)", system: true, genre: $0.element, tracks: 30) }
        let curated = CatalogSection(id: "curated", title: "Curated by SoundCloud", description: "",
                                     items: (0..<6).map { catalogPlaylist($0, title: ["Полночь", "Hex & Lace", "Тёмный сироп", "Crypt Pop", "Колыбельные", "Neon Grave"][$0]) })
        let mixes = CatalogSection(id: "mixes", title: "Made for you", description: "",
                                   items: [catalogPlaylist(40, title: "Your Mix 1", system: true), catalogPlaylist(41, title: "Your Mix 2", system: true)])
        let taste = (lib.fingerprint?.shares.filter { !$0.isOther }.prefix(2) ?? []).enumerated().map { i, g in
            CatalogModel.TasteRow(genre: g, chart: charts[i], related: false, tracks: (0..<8).map { track($0 + i * 5) })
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

    static var playing: TrackState {
        let t = track(0)
        return TrackState(title: t.title, artist: t.artist, artworkURL: t.artworkURL, trackURL: t.permalinkURL,
                          duration: t.durationMs / 1000, position: 64, playing: true, liked: true, canLike: true,
                          shuffle: true, canShuffle: true)
    }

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
                for (suffix, size) in [("", NSSize(width: 1440, height: 900)), ("-full", NSSize(width: 1440, height: 2600))] {
                    let file = dir.appendingPathComponent("\(preset.rawValue)-\(p.name)\(suffix).png")
                    if render(preset: preset, page: p.page, size: size, to: file) { print("wrote", file.path) }
                    else { print("FAILED", file.path); failures += 1 }
                }
            }
            // the player card (its blur cannot be captured), the small window, and the player bar in the narrowest window
            for name in ["card", "mini", "narrow"] where onlyPages == nil || onlyPages!.contains(name) {
                let file = dir.appendingPathComponent("\(preset.rawValue)-\(name).png")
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
        let (window, host, player, _) = makeWindow(page: .home, size: name == "narrow" ? NSSize(width: 860, height: 560) : NSSize(width: 1200, height: 800),
                                                   cardOpen: name == "card")
        player.sleep.start(.minutes(45))
        defer { player.sleep.cancel(); window.orderOut(nil); window.close() }
        return capture(host, to: file)
    }

    private static func capture(_ view: NSView, to file: URL) -> Bool {
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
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

    static func makeWindow(page: NavigationModel.Page, size: NSSize, onScreen: Bool = false, cardOpen: Bool = false)
        -> (NSWindow, NSHostingView<RootView>, NowPlayingBridge, NavigationModel) {
        let nav = NavigationModel()
        nav.page = page
        let api = SCApi()
        let library = LibraryModel(api: api); library.showPreview(PreviewFixtures.library)
        let catalog = CatalogModel(api: api); catalog.showPreview(PreviewFixtures.catalog)
        let home = HomeModel(api: api, catalog: catalog); home.showPreview(PreviewFixtures.home)
        let playlist = PlaylistModel(api: api); playlist.showForPreview(PreviewFixtures.playlistRef, tracks: PreviewFixtures.playlistTracks)
        nav.playlists = playlist
        let player = NowPlayingBridge(); player.showPreview(PreviewFixtures.playing)
        ambience.waveformFor = { _ in URL(string: "https://\(PreviewFixtures.host)/wave/0.json") }
        ambience.update(PreviewFixtures.playing)
        let mini = MiniPlayer()
        let updates = UpdateController(current: AppVersion("0.9.0"), key: nil, fetch: { Data() })
        // SQ_PREVIEW_UPDATE=1 draws the "update available" button in the top bar
        if ProcessInfo.processInfo.environment["SQ_PREVIEW_UPDATE"] == "1", let v = AppVersion("0.9.1") {
            updates.showPreview(UpdateOffer(version: v, notes: "Пример заметок к версии.", url: URL(string: "https://github.com/x")!,
                                            sha256: String(repeating: "0", count: 64), size: 1, signature: Data(count: 64)))
        }
        let root = RootView(nav: nav, theme: theme, webView: webView, api: api, library: library,
                            catalog: catalog, home: home, playlist: playlist, player: player, presence: player.presence, mini: mini, updates: updates, motion: motion, ambience: ambience, pulse: pulse,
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
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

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
