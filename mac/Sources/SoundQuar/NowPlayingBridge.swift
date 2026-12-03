import AppKit
import Combine
import WebKit
import MediaPlayer

struct TrackState: Equatable {
    var title = ""
    var artist = ""
    var artworkURL: URL?
    var trackURL: URL?
    var duration: Double = 0
    var position: Double = 0
    var playing = false
    var liked = false
    var canLike = false          // the site player shows a like button for this track
    var shuffle = false          // the site plays the queue shuffled
    var canShuffle = false       // the site player has its shuffle button
    var skipping = false         // next/previous pressed in the app, the new track has not arrived yet
    var hasTrack: Bool { !title.isEmpty }

    /// Equal apart from the playing position (which changes every second).
    func sameExceptPosition(_ o: TrackState) -> Bool { var a = self, b = o; a.position = 0; b.position = 0; return a == b }
}

/// The optimistic part of the player (stage 20): a Play/Pause or skip pressed in the app shows at once;
/// the page's reports keep it until they agree or the window runs out, then the page's state wins.
enum Optimistic {
    static let window = 1.5         // seconds the page has to confirm Play/Pause
    static let skipWindow = 2.5     // seconds the page has to bring the next track

    /// `incoming` is a fresh report from the page; `current` is what the bar shows.
    static func merge(_ incoming: inout TrackState, current: TrackState, expect: inout Bool?, until: Date,
                      skipUntil: Date, now: Date) {
        if let e = expect {
            if incoming.playing == e || now >= until { expect = nil } else { incoming.playing = e }
        }
        if current.skipping, now < skipUntil, incoming.title == current.title { incoming.skipping = true }
    }
}

/// The playing position and duration, published on their own: the site reports the position every second,
/// and only the few views that show it (player bar time and waveform, the Home hero) should redraw then.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published fileprivate(set) var position: Double = 0
    @Published fileprivate(set) var duration: Double = 0
    @Published fileprivate(set) var playing = false     // the waveforms slide on their own while playing
}

/// What the window frame needs from the player: whether there is a track (to show the bar) and the short
/// notice over it. Kept apart so the whole window does not redraw on every player change.
@MainActor
final class PlayerPresence: ObservableObject {
    @Published fileprivate(set) var hasTrack = false
    @Published fileprivate(set) var notice: String?
}

enum PlayerCommand: String { case play, pause, toggle, next, previous }

/// A like made through the API while the site's player owns the bar: the site's own like button knows nothing about it, so its
/// state is overridden for that track until the track changes.
struct LikeOverride: Equatable {
    var url: URL
    var liked: Bool
    /// Puts the override on a state read from the site; false when it is another track now (the override is over).
    func apply(to s: inout TrackState) -> Bool {
        guard s.trackURL == url else { return false }
        s.liked = liked
        return true
    }
}

/// Receives the player state from bridge.js, publishes it to macOS Now Playing,
/// and turns media keys / Control Center buttons into clicks on the site's player.
@MainActor
final class NowPlayingBridge: NSObject, ObservableObject, WKScriptMessageHandler {
    /// The player state. Views observing the bridge redraw only when something other than the position
    /// changes (track, play/pause, like); the position goes to `clock` (smooth UI, 2026-11-27).
    private(set) var state = TrackState() {
        willSet { if !newValue.sameExceptPosition(state) { objectWillChange.send() } }
        didSet {
            if clock.position != state.position { clock.position = state.position }
            if clock.duration != state.duration { clock.duration = state.duration }
            if clock.playing != state.playing { clock.playing = state.playing }
            if presence.hasTrack != state.hasTrack { presence.hasTrack = state.hasTrack }
            stateChanges.send(state)
        }
    }
    let clock = PlaybackClock()
    let presence = PlayerPresence()
    /// Every state change, the position included (Now Playing, Discord, the ambience pulse).
    let stateChanges = CurrentValueSubject<TrackState, Never>(TrackState())
    /// Called on every state change (used by Discord presence).
    var onChange: ((TrackState) -> Void)?
    private weak var webView: WKWebView?
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?

    /// Preview renders: a made-up track in the player bar.
    func showPreview(_ s: TrackState) { state = s }

    func attach(to webView: WKWebView) {
        self.webView = webView
        Self.registerRemoteCommands(self)
    }

    /// Volume hook, at document start in every frame of the site (it ignores other sites' frames).
    static func makeVolumeScript() -> WKUserScript? {
        guard let src = AppResources.string("volume-hook.js") else { return nil }
        return WKUserScript(source: src, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    // MARK: Own player (stage M4)

    /// The app's own player. While it owns the playing track (`native.active`) the site's reports are ignored and
    /// every command goes to it; when it cannot play a track, the site's player takes that track (the old way).
    private var native: NativePlayback?
    private var openFallback: ((URL) -> Void)?
    var playsInApp: Bool { native?.active == true }

    /// A like or unlike made in the app's own player (the library page follows it).
    var onLikeChanged: ((Track, Bool) -> Void)?
    private var nativeApi: SCApi?
    private var likeStore: LikeStore?
    private var siteLike: LikeOverride?
    private var siteLikeBusy = false
    private var siteTrackCache: (url: URL, track: Track)?
    private var playlistToken = 0

    func configureNative(api: SCApi) {
        nativeApi = api
        let resolver = StreamResolver(api: api)
        let store = LikeStore(fetch: { try await api.likedTrackIds() })
        likeStore = store
        let nb = NativePlayback(
            resolve: { try await resolver.streamURL(trackId: $0.id) },
            report: { t in Task { await api.reportPlay(trackId: t.id) } },
            more: { t in
                guard Prefs.continueAfterList else { return [] }
                return (try? await api.relatedTracks(id: t.id)) ?? []
            },
            likes: LikeBackend(
                isLiked: { await store.isLiked($0) },
                set: { [weak self] t, on in
                    try await api.setLike(trackId: t.id, on: on)
                    store.set(t.id, on: on)
                    self?.onLikeChanged?(t, on)
                }))
        nb.setVolume(muted ? 0 : volume)
        nb.onState = { [weak self] s in self?.nativeState(s) }
        nb.onFallback = { [weak self] t in self?.nativeFallback(t) }
        nb.onNotice = { [weak self] m in self?.show(m, for: 5) }
        native = nb
    }

    private func nativeState(_ s: TrackState) {
        guard s != state else { return }
        state = s
        publish(s)
        onChange?(s)
    }

    private func nativeFallback(_ t: Track) {
        show("Не удалось сыграть в приложении. Запускаю через сайт.", for: 6)
        NSLog("[SoundQuar] own player gave up on track %d, using the site", t.id)
        play(t.permalinkURL, fallback: openFallback ?? { _ in })
    }

    /// Plays `track` and the rest of `list` after it: with the app's own player when it is switched on in Settings,
    /// otherwise (or when that fails) with the site's player.
    func play(_ track: Track, in list: [Track], fallback: @escaping (URL) -> Void) {
        guard Prefs.nativePlayback, let native, webView != nil else { play(track.permalinkURL, fallback: fallback); return }
        openFallback = fallback
        playlistToken += 1                               // a playlist that is still loading must not add to this one
        playToken += 1                                   // a start of the site's player still in progress is cancelled
        pendingURL = nil; pendingFallback = nil
        webView?.evaluateJavaScript("window.__cumulus && window.__cumulus.command('pause')", completionHandler: nil)
        native.setVolume(muted ? 0 : volume)
        native.start(track, in: list, shuffle: shuffleWanted)
    }

    /// Plays a whole playlist, album, mix or chart with the app's own player: the first full track starts at once, the
    /// rest joins the queue as it arrives. `start` (with the `loaded` tracks the page already has) starts from that track.
    /// With the setting off, or when the playlist cannot be read, the site's player takes the playlist as before.
    func playPlaylist(_ ref: PlaylistRef, start: Track? = nil, loaded: [Track] = [], fallback: @escaping (URL) -> Void) {
        guard Prefs.nativePlayback, let native, let api = nativeApi, webView != nil else { play(ref.permalinkURL, fallback: fallback); return }
        openFallback = fallback
        playlistToken += 1
        let my = playlistToken
        playToken += 1
        pendingURL = nil; pendingFallback = nil
        webView?.evaluateJavaScript("window.__cumulus && window.__cumulus.command('pause')", completionHandler: nil)
        native.setVolume(muted ? 0 : volume)
        var started = false
        if let start, !loaded.isEmpty {                  // the page already has tracks: no waiting
            native.start(start, in: loaded, shuffle: shuffleWanted)
            started = true
        } else {
            show("Запускаю…", for: 30)
        }
        Task { @MainActor [weak self] in
            var failure: Error?
            do {
                try await api.playlistTracks(ref) { batch in
                    guard let self, my == self.playlistToken else { return false }
                    if started { native.append(batch); return true }
                    started = true
                    if self.notice == "Запускаю…" { self.show(nil, for: 0) }
                    let first = start.flatMap { s in batch.first { $0.id == s.id } } ?? batch[0]
                    native.start(first, in: batch, shuffle: self.shuffleWanted)
                    return true
                }
            } catch { failure = error }
            guard let self, my == self.playlistToken else { return }
            if !started {                                // nothing playable arrived: the site's player takes it
                if let failure { NSLog("[SoundQuar] playlist could not be read for the own player: %@", String(describing: failure)) }
                self.play(ref.permalinkURL, fallback: fallback)
            } else if let failure {
                NSLog("[SoundQuar] the rest of the playlist could not be loaded: %@", String(describing: failure))
            }
        }
    }

    // MARK: Volume

    /// SoundQuar's volume (0...1). It drives the site's sound directly (the site's own hidden slider,
    /// found at 13%, is no longer taken into account). Kept between launches.
    @Published private(set) var volume: Double = NowPlayingBridge.initialVolume()
    @Published private(set) var muted: Bool = UserDefaults.standard.bool(forKey: "playerMuted")
    private var volumeSynced = false
    private var volumeReported = false

    /// The first launch with direct volume starts at 15% (about the loudness heard before, when the
    /// site's 13% was multiplied in), so the sound does not suddenly get 7-8 times louder.
    private static func initialVolume() -> Double {
        let d = UserDefaults.standard
        if !d.bool(forKey: "volumeDirect") {
            d.set(true, forKey: "volumeDirect")
            d.set(VolumeMath.firstDirectVolume, forKey: "playerVolume")
        }
        return VolumeMath.clamp(d.object(forKey: "playerVolume") as? Double ?? VolumeMath.firstDirectVolume)
    }

    /// `commit` is false while the slider is being dragged (only the page is updated then).
    func setVolume(_ v: Double, commit: Bool = true) {
        volume = VolumeMath.clamp(v)
        if volume > 0 && muted { muted = false }
        pushVolume(save: commit)
    }

    func toggleMute() {
        muted.toggle()
        if !muted && volume == 0 { volume = 0.5 }
        pushVolume(save: true)
    }

    /// The response bench (SQ_BENCH_LIVE): silence the page while it toggles Play/Pause, nothing saved.
    func benchSilence(_ on: Bool) {
        webView?.evaluateJavaScript("window.__sqSetVolume ? window.__sqSetVolume(\(volume), \(on || muted)) : 'no_hook'", completionHandler: nil)
    }

    private func pushVolume(save: Bool) {
        native?.setVolume(muted ? 0 : volume)
        if save {
            UserDefaults.standard.set(volume, forKey: "playerVolume")
            UserDefaults.standard.set(muted, forKey: "playerMuted")
        }
        let js = "window.__sqSetVolume ? window.__sqSetVolume(\(volume), \(muted)) : 'no_hook'"
        webView?.evaluateJavaScript(js) { [weak self] result, _ in
            Task { @MainActor in
                guard let self, save, !self.volumeReported, let info = result as? String else { return }
                // Once per launch: what the page has (counts only), to tell why volume might not work.
                self.volumeReported = true
                NSLog("[SoundQuar] volume: %@", info)
                Self.appendDiagnostics("volume \(info)")
            }
        }
    }

    static func makeScript() -> WKUserScript? {
        guard let src = AppResources.string("bridge.js") else { return nil }
        return WKUserScript(source: src, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }

    // MARK: JS -> Swift

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any] else { return }
        if !volumeSynced && d["playResult"] == nil {
            volumeSynced = true                        // the page is alive: give it the saved volume
            pushVolume(save: false)
        }
        if let code = d["playResult"] as? String { handlePlayResult(code); return }
        if let xy = d["playClick"] as? [NSNumber], xy.count == 2 {
            if pendingURL != nil { clickInPage(x: xy[0].doubleValue, y: xy[1].doubleValue) }
            return
        }
        if let xy = d["actionClick"] as? [NSNumber], xy.count == 2 {
            // Only right after the user pressed seek or like in the app; the page cannot click on its own.
            if Date() < actionAllowedUntil {
                actionAllowedUntil = .distantPast
                clickInPage(x: xy[0].doubleValue, y: xy[1].doubleValue)
            }
            return
        }
        if playsInApp { return }                         // the app's own player owns the bar now
        var s = TrackState()
        s.title = d["title"] as? String ?? ""
        s.artist = d["artist"] as? String ?? ""
        s.artworkURL = (d["artwork"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        s.trackURL = (d["url"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        s.duration = (d["duration"] as? NSNumber)?.doubleValue ?? 0
        s.position = (d["position"] as? NSNumber)?.doubleValue ?? 0
        s.playing = (d["playing"] as? NSNumber)?.boolValue ?? false
        s.liked = (d["liked"] as? NSNumber)?.boolValue ?? false
        s.canLike = (d["canLike"] as? NSNumber)?.boolValue ?? false
        s.shuffle = (d["shuffle"] as? NSNumber)?.boolValue ?? false
        s.canShuffle = (d["canShuffle"] as? NSNumber)?.boolValue ?? false
        keepShuffle(&s)
        if let o = siteLike, !o.apply(to: &s) { siteLike = nil }
        Optimistic.merge(&s, current: state, expect: &expectPlaying, until: expectUntil, skipUntil: skipUntil, now: Date())
        guard s != state else { return }
        state = s
        publish(s)
        onChange?(s)
    }

    // MARK: Swift -> JS

    func send(_ command: PlayerCommand) {
        if let native, native.active {
            switch command {
            case .play: native.play()
            case .pause: native.pause()
            case .toggle: native.toggle()
            case .next: native.next()
            case .previous: native.previous()
            }
            return
        }
        webView?.evaluateJavaScript("window.__cumulus && window.__cumulus.command('\(command.rawValue)')",
                                    completionHandler: nil)
        // Show the result at once; the page confirms within a moment (stage 20, response).
        guard state.hasTrack else { return }
        let now = Date()
        switch command {
        case .toggle, .play, .pause:
            let target = command == .toggle ? !state.playing : command == .play
            guard target != state.playing else { return }
            expectPlaying = target
            expectUntil = now.addingTimeInterval(Optimistic.window)
            state.playing = target
            resync(after: Optimistic.window + 0.1)
        case .next, .previous:
            skipUntil = now.addingTimeInterval(Optimistic.skipWindow)
            state.skipping = true
            resync(after: Optimistic.skipWindow + 0.1)
        }
    }

    // Optimistic play/pause and skip: what the bar shows until the page confirms.
    private var expectPlaying: Bool?
    private var expectUntil = Date.distantPast
    private var skipUntil = Date.distantPast
    private var resyncTask: Task<Void, Never>?

    /// When the page has not confirmed in time, ask it for its real state again (the bar rolls back).
    private func resync(after seconds: Double) {
        resyncTask?.cancel()
        resyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled else { return }
            self.expectPlaying = nil
            if self.state.skipping { self.state.skipping = false }
            self.webView?.evaluateJavaScript("window.__cumulus && window.__cumulus.resend()", completionHandler: nil)
        }
    }

    private var actionAllowedUntil = Date.distantPast

    /// Seek to a fraction (0...1) of the current track: a real click on the hidden site player's progress bar.
    func seek(to fraction: Double) {
        if let native, native.active { native.seek(toFraction: fraction); return }
        guard state.duration > 0 else { return }
        let f = min(1, max(0, fraction))
        state.position = f * state.duration          // move the bar at once; the page confirms within a second
        runPlayerAction("window.__cumulus ? window.__cumulus.seekTo(\(f)) : 'no_bridge'", name: "seek")
    }

    /// Like / unlike the current track: a real click on the hidden site player's like button.
    func toggleLike() {
        if playsInApp { native?.toggleLike(); return }
        if toggleSiteLike() { return }
        state.liked.toggle()                         // optimistic; the page's state overrides it within a second
        runPlayerAction("window.__cumulus ? window.__cumulus.toggleLike() : 'no_bridge'", name: "like")
    }

    /// While the site's player owns the bar the like is written through the API as well (the click on the hidden site button
    /// fails with "covered" on the site's newer layout). The heart changes at once and goes back if the site refuses.
    /// False when the track or the API is not known: the old click is used then.
    private func toggleSiteLike() -> Bool {
        guard let api = nativeApi, let store = likeStore, let url = state.trackURL else { return false }
        if siteLikeBusy { return true }
        siteLikeBusy = true
        let want = !state.liked
        siteLike = LikeOverride(url: url, liked: want)
        state.liked = want
        Task { @MainActor [weak self] in
            do {
                let track: Track
                if let c = self?.siteTrackCache, c.url == url { track = c.track }
                else {
                    guard let t = try await api.resolveTrack(url) else { throw SCApi.ApiError.badResponse }
                    self?.siteTrackCache = (url, t)
                    track = t
                }
                try await api.setLike(trackId: track.id, on: want)
                store.set(track.id, on: want)
                self?.onLikeChanged?(track, want)
            } catch {
                guard let self else { return }
                NSLog("[SoundQuar] like through the API failed: %@", String(describing: error))
                if self.state.trackURL == url { self.siteLike = LikeOverride(url: url, liked: !want); self.state.liked = !want }
                self.show(want ? "Не удалось поставить лайк." : "Не удалось убрать лайк.", for: 5)
            }
            self?.siteLikeBusy = false
        }
        return true
    }

    // MARK: Shuffle

    /// What the user chose in SoundQuar (off unless they turned it on): the site keeps its own setting
    /// between visits, so it is brought back to this whenever it differs.
    private(set) var shuffleWanted = UserDefaults.standard.bool(forKey: "shuffle")
    private var shuffleExpectUntil = Date.distantPast
    private var shuffleTries = 0
    private var shuffleRetryAfter = Date.distantPast

    func setShuffle(_ on: Bool) {
        shuffleWanted = on
        UserDefaults.standard.set(on, forKey: "shuffle")
        shuffleTries = 0
        if let native, native.active { native.setShuffle(on); return }
        applyShuffle()
    }

    private func applyShuffle() {
        shuffleExpectUntil = Date().addingTimeInterval(2)
        shuffleRetryAfter = Date().addingTimeInterval(4)
        shuffleTries += 1
        if state.shuffle != shuffleWanted { state.shuffle = shuffleWanted }   // shown at once
        runPlayerAction("window.__cumulus && window.__cumulus.setShuffle ? window.__cumulus.setShuffle(\(shuffleWanted)) : 'no_bridge'",
                        name: "shuffle")
    }

    /// A fresh report from the page: shows the chosen setting while the site catches up, and puts the
    /// site back to it when it differs (at most 3 tries in a row, so a site that refuses is not clicked forever).
    private func keepShuffle(_ s: inout TrackState) {
        guard s.canShuffle else { return }
        if s.shuffle == shuffleWanted { shuffleTries = 0; return }
        if Date() < shuffleExpectUntil { s.shuffle = shuffleWanted; return }
        guard shuffleTries < 3, Date() >= shuffleRetryAfter else { return }
        Task { @MainActor [weak self] in self?.applyShuffle() }
        s.shuffle = shuffleWanted
    }

    private func runPlayerAction(_ script: String, name: String) {
        guard let webView else { return }
        actionAllowedUntil = Date().addingTimeInterval(1.5)
        webView.evaluateJavaScript(script) { [weak self] result, error in
            Task { @MainActor in
                let code = (result as? String) ?? (error.map { "js_error: \(Self.brief($0))" } ?? "no_result")
                guard code != "ok", let self else { return }
                self.actionAllowedUntil = .distantPast
                NSLog("[SoundQuar] %@ failed: %@", name, String(code.prefix(120)))
                Self.appendDiagnostics("\(name) \(code)")
                let what = name == "seek" ? "перемотать" : name == "shuffle" ? "переключить перемешивание" : "поставить лайк"
                self.show("Не удалось \(what) (\(code.split(separator: " ").first ?? "")).", for: 5)
            }
        }
    }

    /// Short message shown over the player area ("Запускаю…", or why starting failed).
    private(set) var notice: String? { didSet { if presence.notice != notice { presence.notice = notice } } }

    private var pendingURL: URL?
    private var pendingFallback: ((URL) -> Void)?
    private var playToken = 0

    /// Opens a soundcloud.com track or playlist inside the site and presses its Play button.
    /// The page reports back with a result code (it survives full page loads). `fallback` is called with
    /// the URL when automatic start fails, so the page is simply opened for the user.
    func play(_ url: URL?, fallback: @escaping (URL) -> Void) {
        guard let url, let host = url.host, host.hasSuffix("soundcloud.com") else { return }
        playlistToken += 1
        native?.deactivate()                             // the site plays this one
        guard let webView else { NSLog("[SoundQuar] play: no web view"); fallback(url); return }

        playToken += 1
        let token = playToken
        pendingURL = url
        pendingFallback = fallback
        show("Запускаю…", for: 30)

        let script = "window.__cumulus ? window.__cumulus.playUrl(\(Self.jsLiteral(url.absoluteString))) : 'no_bridge'"
        webView.evaluateJavaScript(script) { [weak self] result, error in
            Task { @MainActor in
                guard let self, token == self.playToken, self.pendingURL != nil else { return }
                if let error {
                    self.failPlay("js_error: \(Self.brief(error))")
                } else if (result as? String) != "queued" {
                    self.failPlay((result as? String) ?? "no_result")
                }
            }
        }
        Task { @MainActor [weak self] in          // safety net: the page never answered
            // Page side: up to 14 s to find the button (24 s for a row of a long playlist) + 6.3 s to confirm.
            try? await Task.sleep(nanoseconds: 38_000_000_000)
            guard let self, token == self.playToken, self.pendingURL != nil else { return }
            self.failPlay("timeout")
        }
    }

    /// A real mouse click (the page sees it as trusted) at a point of the site, in CSS pixels of the web
    /// view. Sent straight to the web view, so it works while a native page covers the site. Callers allow it only
    /// while the user's own action is pending (a play request, or seek/like within 1.5 s), so the page
    /// cannot click on its own.
    private func clickInPage(x: Double, y: Double) {
        guard let wv = webView, let win = wv.window else { return }
        let zoom = wv.pageZoom > 0 ? Double(wv.pageZoom) * Double(wv.magnification) : 1
        let px = x * zoom, py = y * zoom
        guard px >= 0, py >= 0, px <= Double(wv.bounds.width), py <= Double(wv.bounds.height) else { return }
        let inView = NSPoint(x: px, y: wv.isFlipped ? py : Double(wv.bounds.height) - py)
        let inWindow = wv.convert(inView, to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: win.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            if type == .leftMouseDown { wv.mouseDown(with: e) } else { wv.mouseUp(with: e) }
        }
    }

    private func handlePlayResult(_ code: String) {
        guard pendingURL != nil else { return }
        NSLog("[SoundQuar] play result: %@", String(code.prefix(60)))   // a result code, never an address
        if code == "started" || code == "already_playing" {
            pendingURL = nil; pendingFallback = nil
            show(nil, for: 0)
        } else {
            failPlay(code)
        }
    }

    private func failPlay(_ code: String) {
        guard let url = pendingURL, let fallback = pendingFallback else { return }
        pendingURL = nil; pendingFallback = nil
        NSLog("[SoundQuar] play failed: %@", String(code.prefix(160)))
        Self.appendDiagnostics(code)
        let short = code.split(separator: " ").first.map(String.init) ?? code
        show("Не удалось запустить автоматически (\(short)). Открываю страницу на сайте.", for: 8)
        fallback(url)
    }

    /// Full failure details (class names, labels, sizes; never page text or addresses), only while the
    /// debug option in Settings is on.
    private static func appendDiagnostics(_ code: String) {
        guard ApiDebugLog.enabled else { return }
        let url = ApiDebugLog.logURL.deletingLastPathComponent().appendingPathComponent("play-diagnostics.log")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(code)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private static func brief(_ error: Error) -> String {
        let ns = error as NSError
        let text = (ns.userInfo["WKJavaScriptExceptionMessage"] as? String) ?? ns.localizedDescription
        return String(text.prefix(90))
    }

    private static func jsLiteral(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let j = String(data: d, encoding: .utf8) else { return "\"\"" }
        return String(j.dropFirst().dropLast())
    }

    private func show(_ text: String?, for seconds: Double) {
        notice = text
        guard let text, seconds > 0 else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if notice == text { notice = nil }
        }
    }

    // MARK: Now Playing

    private func publish(_ s: TrackState) {
        let center = MPNowPlayingInfoCenter.default()
        guard s.hasTrack else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: s.title,
            MPMediaItemPropertyArtist: s.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: s.position,
            MPNowPlayingInfoPropertyPlaybackRate: s.playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if s.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = s.duration }
        if let art = artwork, artworkURL == s.artworkURL { info[MPMediaItemPropertyArtwork] = art }
        center.nowPlayingInfo = info
        center.playbackState = s.playing ? .playing : .paused

        if let url = s.artworkURL, url != artworkURL { loadArtwork(url) }
    }

    private func loadArtwork(_ url: URL) {
        artworkURL = url
        artwork = nil
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = NSImage(data: data) else { return }
            let art = Self.makeArtwork(image)
            await MainActor.run {
                guard let self, self.artworkURL == url else { return }
                self.artwork = art
                self.publish(self.state)
            }
        }
    }

    // Built outside the main actor: MediaPlayer calls this closure on a background queue.
    nonisolated private static func makeArtwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    nonisolated private static func registerRemoteCommands(_ bridge: NowPlayingBridge) {
        let rc = MPRemoteCommandCenter.shared()
        func bind(_ cmd: MPRemoteCommand, _ pc: PlayerCommand) {
            cmd.isEnabled = true
            cmd.addTarget { [weak bridge] _ in
                Task { @MainActor in bridge?.send(pc) }
                return .success
            }
        }
        bind(rc.playCommand, .play)
        bind(rc.pauseCommand, .pause)
        bind(rc.togglePlayPauseCommand, .toggle)
        bind(rc.nextTrackCommand, .next)
        bind(rc.previousTrackCommand, .previous)
    }
}
