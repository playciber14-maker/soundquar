import AppKit
import Combine
import WebKit

/// The playing track with what the big screen draws of it.
@MainActor
final class NowSong {
    let entry: Int, track: Track
    /// Seconds, as the player says (a little different from what SoundCloud says).
    var duration: Double
    @Published private(set) var look: CoverLook?
    /// Loudness, 0...1, as finely as SoundCloud has it (1800 values); nil: on its way, empty: there is none.
    @Published private(set) var samples: [Float]?
    /// A cover that is in memory already: seen at once, while its colours are still being looked for.
    private(set) var quick: CGImage?
    /// There is no cover to wait for.
    private(set) var failed = false

    init(entry: Int, track: Track, duration: Double) { (self.entry, self.track, self.duration) = (entry, track, duration) }

    private var tasks: [Task<Void, Never>] = []

    func load(waveform: @escaping (URL) async -> URL?) {
        let cover = track.artworkURL ?? track.artistAvatarURL, cache = ImageCache.shared
        let big = Artwork.sized(cover, "t1080x1080"), middle = Artwork.sized(cover, "t500x500")
        quick = cache.cached(big, .large) ?? cache.cached(middle, .color) ?? cache.cached(Artwork.sized(cover, "t200x200"), .color)
        failed = cover == nil
        let ground = RGB(hex: SQDesign.tokens.contentTop), ink = RGB(hex: SQDesign.tokens.textPrimary), bar = TapeView.barColour(SQDesign.preset)
        func take(_ i: CGImage) async {
            let known = look?.accent
            let l = await Task.detached(priority: .userInitiated) { CoverLook(i, ground: ground, ink: ink, bar: bar, known: known) }.value
            if let l, !Task.isCancelled { look = l }
        }
        tasks.forEach { $0.cancel() }
        tasks = [Task {
            if let quick { await take(quick) }
            if cover != nil, cache.cached(big, .large) == nil || look == nil {
                if look == nil || cache.cached(middle, .color) == nil, let m = await cache.load(middle, .color) { await take(m) }
                if let b = await cache.load(big, .large) { await take(b) }
            }
            if look == nil, !Task.isCancelled { failed = true; look = nil }
        }, Task {
            var wave = track.waveformURL
            if wave == nil, let page = track.permalinkURL { wave = await waveform(page) }
            let s = await Waveform.all(wave)
            if !Task.isCancelled { samples = s }
        }]
    }
    func stop() { tasks.forEach { $0.cancel() }; tasks = [] }

    private static var blanks: [String: CGImage] = [:]
    /// Instead of a cover: a note on the theme's own colour.
    static func blank(_ ground: NSColor, _ ink: NSColor) -> CGImage? {
        let key = "\(ground) \(ink)"
        if let b = blanks[key] { return b }
        let n = 600.0
        guard let c = CGContext(data: nil, width: Int(n), height: Int(n), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        ground.setFill(); NSRect(x: 0, y: 0, width: n, height: n).fill()
        let how = NSImage.SymbolConfiguration(pointSize: 150, weight: .regular).applying(.init(paletteColors: [ink.withAlphaComponent(0.55)]))
        if let s = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?.withSymbolConfiguration(how) {
            s.draw(in: NSRect(x: (n - s.size.width) / 2, y: (n - s.size.height) / 2, width: s.size.width, height: s.size.height))
        }
        blanks[key] = c.makeImage()
        return blanks[key]
    }
}

/// What the window under the big screen needs to know: nothing of it is drawn while it is covered.
@MainActor
final class NowUnder: ObservableObject {
    @Published fileprivate(set) var covered = false
    /// The small cover of the player bar has left its place.
    @Published fileprivate(set) var coverAway = false
}

/// The second in the numbers under the cover, apart from the rest: only they are drawn anew.
@MainActor
final class NowTime: ObservableObject { @Published var second = 0 }

/// The big "Сейчас играет" screen (0.15.0): opens with a click on the cover in the player bar, only in the plain themes.
@MainActor
final class NowScreen: ObservableObject {
    enum Phase { case closed, opening, open, closing }
    enum Tab { case words, queue }

    @Published private(set) var phase = Phase.closed
    @Published var tab = Tab.words { didSet { if tab != oldValue { sides() } } }
    /// The colour of the cover, and what is written on it.
    @Published private(set) var accent = RGB(1, 1, 1)
    @Published private(set) var on = RGB(0, 0, 0)
    @Published private(set) var song: NowSong?
    /// There is a picture in the corner (else the note).
    @Published private(set) var pictured = false
    let under = NowUnder(), time = NowTime()
    let lyrics: LyricsModel
    /// Where the small cover of the player bar is, in the window's own points from the top left. Not published: nobody is drawn for it.
    var barCover: CGRect?
    /// What the player said last.
    private(set) var reported = (position: 0.0, playing: false)

    private(set) weak var tape: TapeView?
    private weak var player: NowPlayingBridge?
    private weak var mini: MiniPlayer?
    private weak var window: NSWindow?
    private var waveform: (URL) async -> URL? = { _ in nil }
    private var subs: Set<AnyCancellable> = [], lookSub: AnyCancellable?
    private var state = TrackState(), entry: QueueEntry?, ahead: Set<Int> = [], newest = 0
    private var turn = 0
    /// Another track: 1 from below, -1 from above, 0 at once (checks).
    var changed: ((Double) -> Void)?

    init(lyrics: LyricsModel? = nil) { self.lyrics = lyrics ?? LyricsModel() }

    func attach(player: NowPlayingBridge, mini: MiniPlayer? = nil, window: NSWindow? = nil, waveform: @escaping (URL) async -> URL? = { _ in nil }) {
        (self.player, self.mini, self.window, self.waveform) = (player, mini, window, waveform)
        subs = []
        player.queue.$current.combineLatest(player.stateChanges).sink { [weak self] e, s in self?.take(e, s) }.store(in: &subs)
        player.queue.$upcoming.sink { [weak self] l in DispatchQueue.main.async { self?.ahead = Set(l.map(\.id)); self?.newest = max(self?.newest ?? 0, l.last?.id ?? 0) } }.store(in: &subs)
        lyrics.$state.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.sides(); self?.tape?.wordsChanged() }.store(in: &subs)
        NotificationCenter.default.publisher(for: Prefs.lyricsChanged).receive(on: RunLoop.main).sink { [weak self] _ in self?.lyrics.chosen() }.store(in: &subs)
    }

    /// There is a track, and the theme has the screen.
    var available: Bool { SQDesign.plain && state.hasTrack && entry != nil }
    var isShown: Bool { phase == .open || phase == .opening }

    // MARK: The player

    private func take(_ e: QueueEntry?, _ s: TrackState) {
        state = s
        let before = entry
        if let e { entry = e } else if !s.hasTrack { entry = nil }
        guard s.hasTrack, let e = entry else { if phase != .closed { finish() }; return }
        if e.id != before?.id { newest = max(newest, before?.id ?? 0) }
        // the queue and the state tell of a new track one after the other: until they agree nothing is shown
        guard e.track.permalinkURL == nil || s.trackURL == nil || e.track.permalinkURL == s.trackURL else { return }
        reported = (s.position, s.playing)
        guard phase != .closed else { return }
        if let song, song.entry == e.id {
            if s.duration > 0 { song.duration = s.duration }
            tape?.report(s.position, playing: s.playing)
            return
        }
        let forward = song == nil || ahead.contains(e.id) || e.id > max(newest, song!.entry)
        start(e, forward ? 1 : -1)
    }

    private func start(_ e: QueueEntry, _ direction: Double) {
        song?.stop()
        let n = NowSong(entry: e.id, track: e.track, duration: state.duration > 0 ? state.duration : e.track.durationMs / 1000)
        song = n
        n.load(waveform: waveform)
        lookSub = n.$look.receive(on: RunLoop.main).sink { [weak self, weak n] l in
            guard let self, let n, self.song === n else { return }
            if self.pictured != (l != nil), l != nil || n.failed { self.pictured = l != nil }
            if let l { self.colours(l.accent, l.on) } else if n.failed { self.colours(nil, nil) }
        }
        let t = e.track
        changed?(direction)
        lyrics.show(.init(id: t.id, title: t.title, user: t.artist, credit: t.credit, duration: (t.fullMs ?? t.durationMs) / 1000, piece: t.isPiece))
        tape?.show(n, direction: direction)
        sides()
    }
    private func colours(_ a: RGB?, _ b: RGB?) {
        let a = a ?? RGB(hex: SQDesign.tokens.textPrimary), b = b ?? RGB(hex: SQDesign.tokens.onAccent)
        if accent != a { accent = a }
        if on != b { on = b }
    }

    /// What is to the right of the cover.
    enum Side: Equatable { case sound, words, question, loose([String]), queue }
    var side: Side {
        if tab == .queue { return .queue }
        switch lyrics.state {
        case .undecided: return .question
        case .ready(.timed): return .words
        case .ready(.loose(let l)): return .loose(l)
        default: return .sound
        }
    }
    /// The button "Текст" does something.
    var hasWords: Bool { switch lyrics.state { case .undecided, .ready, .off: return true; case .looking, .none: return false } }

    private func sides() {
        let s = side
        tape?.showsWords = s == .words
        tape?.aside = s != .words && s != .sound
        objectWillChange.send()
    }
    /// The button "Текст". Turned off in Settings, it asks again.
    func openWords() {
        if tab == .words, lyrics.state == .off { lyrics.ask() } else if lyrics.state == .off { tab = .words; lyrics.ask() } else { tab = .words }
    }

    // MARK: Opening and closing

    func toggle() { isShown ? close() : open() }

    func open() {
        guard phase == .closed, available, let e = entry else { return }
        turn += 1
        player?.closeQueue()
        if mini?.cardOpen == true { mini?.closeCard() }
        if let w = window { w.makeFirstResponder(nil) }
        phase = .opening
        start(e, 0)
        watchKeys(true)
    }

    /// The view is made: it is `tape` from now on.
    func mounted(_ v: TapeView) {
        tape = v
        v.onSeek = { [weak self] t in self?.seekNow(t) }
        if let song { v.show(song, direction: 0) }
        let s = side
        v.showsWords = s == .words; v.aside = s != .words && s != .sound
    }
    /// The view has its size: the small cover may start to grow.
    func placed() {
        guard phase == .opening else { return }
        let mine = turn
        if AppMode.stillBackdrop { phase = .open; under.covered = true; return }
        tape?.open(from: barCover)
        DispatchQueue.main.async { [weak self] in if let self, self.turn == mine { self.under.coverAway = true } }
        DispatchQueue.main.asyncAfter(deadline: .now() + (quiet ? 0 : TapeView.openTime + 0.03)) { [weak self] in
            guard let self, self.turn == mine, self.phase == .opening else { return }
            self.phase = .open; self.under.covered = true
        }
    }
    private var quiet: Bool { MotionGate.current.map { $0.level == .off || $0.reduceMotion } ?? false }

    func close() {
        guard isShown else { return }
        turn += 1
        let mine = turn
        flushSeek()
        under.covered = false                        // what is under it is back before anything moves
        phase = .closing
        watchKeys(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, self.turn == mine else { return }
            self.tape?.close(to: self.mini?.cardOpen == true ? nil : self.barCover)
            DispatchQueue.main.asyncAfter(deadline: .now() + (self.quiet ? 0.18 : TapeView.closeTime)) { [weak self] in
                guard let self, self.turn == mine else { return }
                self.finish()
            }
        }
    }
    /// Nothing plays any more, or the theme has no such screen: gone at once.
    func finish() {
        turn += 1
        watchKeys(false)
        song?.stop(); song = nil; lookSub = nil
        lyrics.show(nil)
        under.covered = false; under.coverAway = false
        phase = .closed
        tab = .words
    }
    /// Another theme: other colours, or no screen at all.
    func themeChanged() {
        guard phase != .closed else { return }
        if SQDesign.plain, let e = entry { phase = .open; under.covered = true; start(e, 0) } else { finish() }
    }

    // MARK: Seeking

    private var wanted: Double?, seekTimer: Timer?
    /// The last seconds the player was asked for (checks).
    private(set) var sought: [Double] = []
    private func seekNow(_ t: Double) {
        guard let song, song.duration > 0 else { return }
        sought.append(t); if sought.count > 8 { sought.removeFirst() }
        player?.seek(to: t / song.duration)
    }
    /// ← and →: the tape goes at once, the player when the key is let go.
    func nudge(_ d: Double) {
        guard let song, let tape else { return }
        let t = min(max(0, song.duration - 0.2), max(0, (wanted ?? tape.clock.value(CACurrentMediaTime())) + d))
        wanted = t
        tape.go(to: t)
        seekTimer?.invalidate()
        let timer = Timer(timeInterval: 0.16, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.flushSeek() } }
        RunLoop.main.add(timer, forMode: .common); seekTimer = timer
    }
    private func flushSeek() {
        seekTimer?.invalidate(); seekTimer = nil
        if let t = wanted { wanted = nil; tape?.go(to: t); seekNow(t) }
    }
    /// The slider for VoiceOver.
    func seek(fraction f: Double) { if let song { tape?.go(to: f * song.duration); seekNow(f * song.duration) } }

    // MARK: Keys

    private var keys: Any?
    private func watchKeys(_ on: Bool) {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = !on || AppMode.preview ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let w = self.window, e.window === w, w.attachedSheet == nil else { return e }
            return self.key(e.keyCode, plain: e.modifierFlags.intersection([.command, .option, .control]).isEmpty, again: e.isARepeat, responder: w.firstResponder) ? nil : e
        }
    }
    /// true: the key was for the big screen. What lies over it (the player card, a new playlist) goes first.
    func key(_ code: UInt16, plain: Bool, again: Bool = false, responder: NSResponder? = nil) -> Bool {
        guard isShown, plain, mini?.cardOpen != true, player?.trackActions.playlists?.draft == nil, !(responder is NSTextView) else { return false }
        // the equalizer lies over it: Esc closes that first, the arrows are for its sliders
        if player?.presence.equalizerOpen == true, code != 49 { if code == 53 { player?.closeEqualizer() }; return code == 53 }
        switch code {
        case 53: close()
        case 49:
            // with the keyboard on a button the space bar presses that button
            if let r = responder as? NSView, r !== window?.contentView, !(r is NSTableView), !(r is WKWebView) { return false }
            if !again { player?.send(.toggle) }
        case 123: nudge(-5)
        case 124: nudge(5)
        default: return false
        }
        return true
    }

    /// Preview pictures and checks: open without an animation.
    func showForPreview(_ s: LyricsModel.State, tab: Tab = .words) {
        open(); lyrics.showPreview(s); self.tab = tab
    }
}
