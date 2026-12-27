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
    var canLike = false          // the like button writes the like to the account
    var shuffle = false          // the queue plays shuffled
    var canShuffle = false       // the shuffle button is shown
    var skipping = false         // next/previous pressed, the new track has not started yet
    var repeatMode = RepeatMode.off
    var hasTrack: Bool { !title.isEmpty }

    /// Equal apart from the playing position (which changes every second).
    func sameExceptPosition(_ o: TrackState) -> Bool { var a = self, b = o; a.position = 0; b.position = 0; return a == b }
}

/// The playing position and duration, published on their own: the player reports the position twice a second,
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
    /// The queue screen is open (0.9.1).
    @Published fileprivate(set) var queueOpen = false
    /// The equalizer's panel is open (0.16.0). It takes the queue's place.
    @Published fileprivate(set) var equalizerOpen = false
}

/// What the queue screen shows (0.9.1), published apart from the player state: only the open queue screen redraws when the
/// queue changes, and nothing redraws when only the position moves.
@MainActor
final class QueueModel: ObservableObject {
    @Published fileprivate(set) var current: QueueEntry?
    @Published fileprivate(set) var upcoming: [QueueEntry] = []
    @Published fileprivate(set) var repeatMode = RepeatMode.off
    /// Changes of the queue so far (tests: the queue screen is told).
    private(set) var version = 0

    /// Preview renders: a made-up queue.
    func showPreview(current: QueueEntry?, upcoming: [QueueEntry], repeatMode: RepeatMode = .off) {
        self.current = current; self.upcoming = upcoming; self.repeatMode = repeatMode
    }

    fileprivate func update(_ q: PlayQueue) {
        version += 1
        let cur = q.currentEntry, up = Array(q.upcomingEntries)
        if current != cur { current = cur }
        if upcoming != up { upcoming = up }
        if repeatMode != q.repeatMode { repeatMode = q.repeatMode }
    }
}

enum PlayerCommand: String { case play, pause, toggle, next, previous }

/// The site never plays music (0.8.0). When its hidden player reports that it plays anyway, it is paused at once. If the
/// user pressed Play on a site page they can see (an artist or a track page inside the app), that track goes to the app's
/// own player; if it is the track the app already has, the app's player simply goes on.
enum SiteGuard {
    struct Action: Equatable {
        var pauseSite = false
        var handOver: URL?          // play this track with the app's own player
        var resumeApp = false       // the same track as the app's: play it there
    }

    static func decide(sitePlaying: Bool, siteTrack: URL?, appTrack: URL?, appPlaying: Bool, siteVisible: Bool) -> Action {
        guard sitePlaying else { return Action() }
        guard siteVisible, let u = siteTrack, let host = u.host?.lowercased(), host == "soundcloud.com" || host.hasSuffix(".soundcloud.com") else { return Action(pauseSite: true) }
        if let a = appTrack, NavigationModel.samePage(a, u) { return Action(pauseSite: true, resumeApp: !appPlaying) }
        return Action(pauseSite: true, handOver: u)
    }
}

/// What a soundcloud.com address is, from the answer of `/resolve`: a track, a playlist (album, mix) or something else.
enum LinkTarget: Equatable {
    case track(Track), playlist(PlaylistRef), none

    static func parse(_ json: Any?) -> LinkTarget {
        guard let d = json as? [String: Any] else { return .none }
        switch d["kind"] as? String {
        case "track": return Track(json: d).map { .track($0) } ?? .none
        case "playlist", "system-playlist": return CatalogPlaylist(json: d).map { .playlist(PlaylistRef($0)) } ?? .none
        default: return .none
        }
    }

    /// A soundcloud.com address typed or pasted into the search field.
    static func link(in text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(" "), let u = URL(string: t.hasPrefix("http") ? t : "https://" + t), u.scheme == "https" || u.scheme == "http",
              let host = u.host?.lowercased(), host == "soundcloud.com" || host.hasSuffix(".soundcloud.com"),
              u.path.count > 1 else { return nil }
        return u
    }
}

/// The player: the app's own player (`NativePlayback`) behind the player bar, the mini player, the menu, media keys and
/// macOS Now Playing. The site's page (bridge.js) only reports its own player's state, so that it can be kept silent.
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
            if !state.hasTrack, presence.queueOpen { presence.queueOpen = false }
            stateAt = Date()
            stateChanges.send(state)
        }
    }
    let clock = PlaybackClock()
    /// The change from one track to the next, for the views that draw it.
    let flow = TrackFlow()
    /// The track that will most likely come next.
    var onUpcoming: ((Track) -> Void)?
    let presence = PlayerPresence()
    /// Every state change, the position included (Now Playing, Discord, the ambience pulse).
    let stateChanges = CurrentValueSubject<TrackState, Never>(TrackState())
    /// Called on every state change (used by Discord presence).
    var onChange: ((TrackState) -> Void)?
    /// Whether the site's page is on screen (then a Play pressed on it is the user's: the track goes to the app's player).
    var siteVisible: () -> Bool = { false }
    private weak var webView: WKWebView?
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?

    /// Fades the sound out and pauses after a chosen time or at the end of the track.
    let sleep = SleepTimer()
    private var stateAt = Date.distantPast           // when `state` was last reported
    /// The sleep timer's part of the loudness (1: none). The user's own volume is not touched by the fade.
    private var fadeGain = 1.0
    /// What the player gets.
    var outputVolume: Double { VolumeMath.output(volume: volume, muted: muted, gain: fadeGain) }

    override init() {
        super.init()
        sleep.playback = { [weak self] in
            guard let self, self.state.hasTrack else { return .init() }
            let s = self.state
            return .init(id: s.trackURL?.absoluteString ?? "\(s.artist) - \(s.title)", position: s.position, duration: s.duration,
                         playing: s.playing, starting: self.playlistStarting, reportedAt: self.stateAt)
        }
        sleep.perform = { [weak self] e in self?.sleepEffect(e) }
        queue.repeatMode = repeatWanted
    }

    /// The sleep timer paused the music and the user has not played anything since: nothing may start by itself.
    private var sleepStopped = false
    private var playlistStarting = false

    private func sleepEffect(_ e: SleepLogic.Effect) {
        switch e {
        case .gain(let g): fadeGain = g; pushVolume(save: false)
        case .pause:
            sleepStopped = true
            if let native, native.active { native.stopContinuing() }
            if state.playing { perform(.pause) }
        case .finished: break
        case .stuck: show("Таймер сна: не удалось поставить на паузу, звук выключен.", for: 10)
        }
    }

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

    // MARK: The app's own player

    /// The app's own player, the only one since 0.8.0. Until the first track is started it is not active and the
    /// commands (media keys, menu) do nothing.
    private var native: NativePlayback?
    var playsInApp: Bool { native?.active == true }

    /// A like or unlike made in the player (the library page follows it).
    var onLikeChanged: ((Track, Bool) -> Void)?
    private var nativeApi: SCApi?
    private var playlistToken = 0
    private var linkToken = 0
    private var keys: Task<Void, Never>?

    func configureNative(api: SCApi) {
        nativeApi = api
        let resolver = StreamResolver(api: api)
        let store = LikeStore(fetch: { try await api.likedTrackIds() })
        let nb = NativePlayback(
            resolve: { try await resolver.stream(trackId: $0.id) },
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
                }),
            // the setting; none while the sleep timer waits for the end of the track (it pauses before the next one)
            crossfade: { [weak self] in self?.crossfadeSeconds ?? 0 },
            // and when that track ends, nothing plays on: not the next track, not a repeat
            stopAtEnd: { [weak self] in self?.sleep.mode == .endOfTrack })
        useNative(nb)
        AudioOutput.watch { [weak nb] in nb?.outputDeviceChanged() }
        WidgetPage.shared.onSound = { [weak self] in self?.keepKeys() }
    }

    /// The crossfade setting (the self-test hands in its own, so the Mac's settings are neither read nor written).
    var crossfadeSetting: () -> Int = { Prefs.crossfadeSeconds }
    /// Seconds of transition the player uses now.
    var crossfadeSeconds: Double { Crossfade.effective(setting: crossfadeSetting(), sleepMode: sleep.mode) }

    /// The equalizer: its settings and its sound (Equalizer/).
    let equalizer = EqualizerModel.ofApp()

    /// Puts `nb` behind the player bar (`configureNative`; the self-test uses a player of local files).
    func useNative(_ nb: NativePlayback) {
        nb.setVolume(outputVolume)
        nb.onState = { [weak self] s in self?.nativeState(s) }
        nb.onNotice = { [weak self] m in self?.show(m, for: 6) }
        nb.onFlow = { [weak self] s in self?.flow.take(s) }
        nb.onUpcoming = { [weak self] t in self?.onUpcoming?(t) }
        nb.setRepeat(repeatWanted)
        nb.setEqualizer(equalizer.sound) { [weak equalizer] in equalizer?.settings.on == true }
        nb.onEqualizer = { [weak self, weak nb] in
            guard let self, let nb, self.equalizer.beyond != nb.beyondEqualizer else { return }
            self.equalizer.beyond = nb.beyondEqualizer
        }
        equalizer.turnedOn = { [weak nb] in nb?.equalizerTurnedOn() }
        nb.onQueue = { [weak self, weak nb] in if let self, let nb, self.native === nb { self.queue.update(nb.queue) } }
        native = nb
        queue.update(nb.queue)
    }

    private func nativeState(_ s: TrackState) {
        guard s != state else { return }
        state = s
        publish(s)
        onChange?(s)
    }

    /// Plays `track` and the rest of `list` after it.
    func play(_ track: Track, in list: [Track]) {
        guard let native else { return }
        userStarts()
        playlistStarting = false
        playlistToken += 1                               // a playlist that is still loading must not add to this one
        linkToken += 1                                   // nor a link that is still being looked up
        silenceSite()
        native.setVolume(outputVolume)
        native.start(track, in: list, shuffle: shuffleWanted)
    }

    /// Plays a whole playlist, album, mix or chart: the first full tracks start at once, the rest joins the queue as it
    /// arrives (50 at a time). `start` (with the `loaded` tracks the page already has) starts from that track.
    func playPlaylist(_ ref: PlaylistRef, start: Track? = nil, loaded: [Track] = []) {
        guard let native, let api = nativeApi else { return }
        userStarts()
        playlistStarting = false
        playlistToken += 1
        linkToken += 1
        let my = playlistToken
        silenceSite()
        native.setVolume(outputVolume)
        var started = false
        if let start, !loaded.isEmpty {                  // the page already has tracks: no waiting
            native.start(start, in: loaded, shuffle: shuffleWanted)
            started = true
        } else {
            playlistStarting = true
            show("Запускаю…", for: 30)
        }
        Task { @MainActor [weak self] in
            var failure: Error?
            do {
                try await api.playlistTracks(ref) { batch in
                    guard let self, my == self.playlistToken else { return false }
                    if started { native.append(batch); return true }
                    started = true
                    self.playlistStarting = false
                    if self.notice == "Запускаю…" { self.show(nil, for: 0) }
                    let first = start.flatMap { s in batch.first { $0.id == s.id } } ?? batch[0]
                    native.start(first, in: batch, shuffle: self.shuffleWanted)
                    return true
                }
            } catch { failure = error }
            guard let self, my == self.playlistToken else { return }
            self.playlistStarting = false
            if !started {
                if let failure { NSLog("[SoundQuar] playlist could not be read: %@", String(describing: failure)) }
                self.show(failure.map { "Не удалось открыть плейлист: \(PlayFailure.reason($0))." }
                          ?? "В плейлисте нет треков, которые можно сыграть.", for: 6)
            } else if let failure {
                NSLog("[SoundQuar] the rest of the playlist could not be loaded: %@", String(describing: failure))
            }
        }
    }

    /// Plays what a soundcloud.com address points to: a track, or a playlist/album (through SoundCloud's API, never the site).
    func playLink(_ url: URL) {
        guard let api = nativeApi else { return }
        userStarts()
        playlistToken += 1
        linkToken += 1
        let my = linkToken
        playlistStarting = true
        show("Запускаю…", for: 30)
        Task { @MainActor [weak self] in
            var target = LinkTarget.none
            var failure: Error?
            do { target = LinkTarget.parse(try await api.resolve(url)) } catch { failure = error }
            guard let self, my == self.linkToken else { return }
            self.playlistStarting = false
            if self.notice == "Запускаю…" { self.show(nil, for: 0) }
            switch target {
            case .track(let t): self.play(t, in: [t])
            case .playlist(let r): self.playPlaylist(r)
            case .none:
                if let failure, !PlayFailure.isNotFound(failure) {
                    self.show("Не удалось открыть ссылку: \(PlayFailure.reason(failure)).", for: 6)
                } else {
                    self.show("По этому адресу нет трека или плейлиста.", for: 6)
                }
            }
        }
    }

    // MARK: The site stays silent

    /// Pauses the site's own player and keeps its sound at zero.
    private func silenceSite() {
        webView?.evaluateJavaScript("window.__cumulus && window.__cumulus.command('pause'); window.__sqSetVolume && window.__sqSetVolume(0, true); 0",
                                    completionHandler: nil)
    }

    private var handedOver: (url: URL, at: Date)?

    /// The site started a track (the user pressed Play on a site page): the app's player takes it.
    private func handOver(_ url: URL) {
        if let h = handedOver, NavigationModel.samePage(h.url, url), Date().timeIntervalSince(h.at) < 10 { return }
        handedOver = (url, Date())
        guard let api = nativeApi else { return }
        Task { @MainActor [weak self] in
            let t = try? await api.resolveTrack(url)
            guard let self else { return }
            if let t { self.play(t, in: [t]) } else { self.show("Не удалось открыть этот трек в приложении.", for: 5) }
        }
    }

    // MARK: Volume

    /// SoundQuar's volume (0...1), for the app's own player. Kept between launches. The site's sound is always 0.
    @Published private(set) var volume: Double = NowPlayingBridge.initialVolume()
    @Published private(set) var muted: Bool = UserDefaults.standard.bool(forKey: "playerMuted")
    private var volumeSynced = false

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

    /// `commit` is false while the slider is being dragged (nothing is saved then).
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

    /// The response bench (SQ_BENCH_LIVE): silence the player while it toggles Play/Pause, nothing saved.
    func benchSilence(_ on: Bool) {
        native?.setVolume(on ? 0 : outputVolume)
    }

    private func pushVolume(save: Bool) {
        native?.setVolume(outputVolume)
        if save {
            UserDefaults.standard.set(volume, forKey: "playerVolume")
            UserDefaults.standard.set(muted, forKey: "playerMuted")
        }
    }

    static func makeScript() -> WKUserScript? {
        guard let src = AppResources.string("bridge.js") else { return nil }
        return WKUserScript(source: src, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }

    // MARK: JS -> Swift

    /// The site's player reports its state. It is never shown: it only tells whether the site has started playing.
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any] else { return }
        siteReported(d)
    }

    /// One report of the site's player (bridge.js). Anything else the page posts is ignored.
    func siteReported(_ d: [String: Any]) {
        if !volumeSynced {
            volumeSynced = true                        // the page is alive: its sound goes to zero
            silenceSite()
        }
        let playing = (d["playing"] as? NSNumber)?.boolValue ?? false
        let url = (d["url"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        let a = SiteGuard.decide(sitePlaying: playing, siteTrack: url, appTrack: playsInApp ? state.trackURL : nil,
                                 appPlaying: state.playing, siteVisible: siteVisible())
        if a.pauseSite { silenceSite() }
        if a.resumeApp { send(.play) }
        if let u = a.handOver { handOver(u) }
    }

    // MARK: Commands

    /// A command of the user (the player bar, the mini player, the menu, media keys).
    func send(_ command: PlayerCommand) {
        switch command {
        case .play: userPlays()
        case .toggle: if !state.playing { userPlays() }
        case .next, .previous: userPlays(); sleep.userChangesTrack(within: 5)
        case .pause: break
        }
        perform(command)
    }

    /// The user starts something: a finishing sleep timer lets go, "end of track" means the new track.
    private func userStarts() { userPlays(); sleep.userChangesTrack(within: 40) }
    private func userPlays() { sleepStopped = false; sleep.userPlays() }

    private func perform(_ command: PlayerCommand) {
        guard let native, native.active else { return }      // nothing started yet: nothing to control (the site never plays)
        switch command {
        case .play: native.play()
        case .pause: native.pause()
        case .toggle: native.toggle()
        case .next: native.next()
        case .previous: native.previous()
        }
    }

    /// Seek to a fraction (0...1) of the current track.
    func seek(to fraction: Double) {
        guard let native, native.active else { return }
        native.seek(toFraction: fraction)
    }

    /// Like / unlike the current track (written to the account through SoundCloud's API).
    func toggleLike() {
        guard let native, native.active else { return }
        native.toggleLike()
    }

    // MARK: Shuffle

    /// What the user chose in SoundQuar (off unless they turned it on). Kept between launches.
    private(set) var shuffleWanted = UserDefaults.standard.bool(forKey: "shuffle")

    func setShuffle(_ on: Bool) {
        shuffleWanted = on
        UserDefaults.standard.set(on, forKey: "shuffle")
        native?.setShuffle(on)
    }

    // MARK: Repeat (0.9.1)

    /// Off, the list or one track. Kept between launches (`repeatMode`; the self-test hands in its own store).
    var repeatStore: UserDefaults = .standard {
        didSet { repeatWanted = RepeatMode.stored(repeatStore.object(forKey: "repeatMode")); native?.setRepeat(repeatWanted); syncQueue() }
    }
    private(set) lazy var repeatWanted = RepeatMode.stored(repeatStore.object(forKey: "repeatMode"))

    func setRepeat(_ m: RepeatMode) {
        repeatWanted = m
        repeatStore.set(m.rawValue, forKey: "repeatMode")
        native?.setRepeat(m)
        syncQueue()
    }

    /// The button: off → list → track → off.
    func cycleRepeat() { setRepeat(repeatWanted.following) }

    // MARK: The queue screen and "Play next" / "Add to queue" (0.9.1)

    let queue = QueueModel()
    /// "Play next" / "Add to queue" for the pages (one object, so the pages are not redrawn for a new one).
    private(set) lazy var trackActions = TrackQueueActions(player: self)

    private func syncQueue() {
        if let native { queue.update(native.queue) } else if queue.repeatMode != repeatWanted { queue.repeatMode = repeatWanted }
    }

    func toggleQueue() { presence.queueOpen.toggle(); if presence.queueOpen, presence.equalizerOpen { presence.equalizerOpen = false } }
    func toggleEqualizer() { presence.equalizerOpen.toggle(); if presence.equalizerOpen { closeQueue() } }
    func openEqualizer() { if !presence.equalizerOpen { toggleEqualizer() } }
    func closeEqualizer() { if presence.equalizerOpen { presence.equalizerOpen = false } }
    /// Preview renders: the queue screen open.
    func showQueueForPreview() { presence.queueOpen = true }
    func closeQueue() { if presence.queueOpen { presence.queueOpen = false } }

    /// "Play next" (`next`) or "Add to queue" from a track card or row. With nothing playing the track starts.
    func enqueue(_ t: Track, next: Bool) {
        guard let native else { return }
        guard native.active else { play(t, in: [t]); return }
        if native.enqueue(t, next: next) {
            show(next ? "Следующим: «\(t.title)»" : "В очереди: «\(t.title)»", for: 3)
        }
    }

    /// A click on a track in the queue screen.
    func playQueued(entry id: Int) {
        guard let native, native.active else { return }
        userStarts()
        native.playQueued(entry: id)
    }

    func removeQueued(entry id: Int) { native?.removeQueued(entry: id) }
    func moveQueued(from source: IndexSet, to destination: Int) { native?.moveQueued(from: source, to: destination) }

    /// "Clear next": also a playlist that is still loading stops adding to the queue.
    func clearUpcoming() {
        guard let native, native.active else { return }
        playlistToken += 1
        native.clearUpcoming()
    }

    // MARK: Notice

    /// Short message shown over the player area ("Запускаю…", a skipped track, a preview).
    private(set) var notice: String? { didSet { if presence.notice != notice { presence.notice = notice } } }

    /// A message of another part of the app (Access/SiteAccess), in the same place.
    func say(_ text: String, for seconds: Double) { show(text, for: seconds) }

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

    /// As soon as SoundCloud's own player sounds, WebKit tells macOS that it is the one playing: the media keys and Control
    /// Center would go to it, without a title. An app that starts to play anew gets them back, so SoundQuar says so again.
    private func keepKeys() {
        keys?.cancel()
        keys = Task { @MainActor [weak self] in
            for wait in [0.3, 0.7, 1.5, 3.0] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard let self, !Task.isCancelled, self.state.playing else { return }
                MPNowPlayingInfoCenter.default().playbackState = .paused
                self.publish(self.state)
            }
        }
    }

    private func loadArtwork(_ url: URL) {
        artworkURL = url
        artwork = nil
        Task { [weak self] in
            guard let (data, _) = try? await Net.data(from: url),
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
