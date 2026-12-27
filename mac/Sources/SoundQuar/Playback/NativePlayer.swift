import AVFoundation
import Foundation

/// How often a failed load is retried, and how long to wait before each retry (the idea of the retry ladder in
/// SoundCloud-Desktop's engine.rs, MIT). After the last delay the failure is reported.
struct RetryPolicy: Equatable {
    var delays: [Double] = [0.3, 0.8, 2.0]
    /// How long one stream may take to open before that try counts as failed (seconds).
    var openTimeout: Double = 15
    /// A track that has not started playing this long after it was chosen fails, so the caller can hand it to the site (seconds).
    var startTimeout: Double = 30
    /// A playing track that makes no progress this long (buffering) is loaded again from where it stood (seconds).
    var stallTimeout: Double = 30
    /// After a pause this long the signed stream address may have expired: Play asks for a fresh one (seconds).
    var staleAfter: Double = 600
    /// Pause before attempt number `attempt` (0 = the first try, no pause), or nil when the tries are used up.
    func delay(before attempt: Int) -> Double? {
        if attempt == 0 { return 0 }
        return attempt - 1 < delays.count ? delays[attempt - 1] : nil
    }
}

/// An error that retrying cannot fix (a preview-only or blocked track, a missing one): the load fails at once instead of
/// going through the retry ladder.
protocol PermanentFailing { var isPermanent: Bool { get } }

extension StreamError: PermanentFailing {
    var isPermanent: Bool { self != .badAddress }
}

extension SCApi.ApiError: PermanentFailing {
    var isPermanent: Bool {
        if case .http(let code) = self { return ["http_403", "http_404", "http_451"].contains(code) }
        return false
    }
}

/// Why a track could not be played, in words for the user ("Не удалось сыграть «…»: <reason>").
enum PlayFailure {
    static func reason(_ error: Error) -> String {
        if let e = error as? StreamError {
            switch e {
            case .noMedia: return "SoundCloud не дал адрес звука"
            case .noPlayableFormat: return "нет подходящего формата звука"
            case .badAddress: return "SoundCloud вернул неверный адрес потока"
            case .refused: return "трек защищён, SoundCloud не дал его сыграть"
            }
        }
        if let e = error as? SCApi.ApiError {
            switch e {
            case .http("http_404"): return "трек удалён или недоступен"
            case .http("http_403"), .http("http_451"): return "доступ к треку закрыт"
            case .http(let code): return "SoundCloud ответил ошибкой (\(code))"
            case .notReady: return "нет входа в SoundCloud"
            case .timedOut: return "SoundCloud не ответил"
            case .webViewMissing, .badResponse: return "неожиданный ответ SoundCloud"
            }
        }
        return "ошибка сети"
    }

    /// SoundCloud answered 404 (a deleted track, a page that is not a track or playlist).
    static func isNotFound(_ error: Error) -> Bool {
        if case .http("http_404") = error as? SCApi.ApiError { return true }
        return false
    }

    /// 403/404 for a track that already played: the signed address most likely expired, so a fresh one is asked for
    /// instead of giving up on the track.
    static func isExpiredAddress(_ error: Error) -> Bool {
        if case .http(let code) = error as? SCApi.ApiError { return code == "http_403" || code == "http_404" }
        return false
    }
}

/// True for the first caller only (thread-safe).
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func first() -> Bool { lock.lock(); defer { lock.unlock() }; if used { return false }; used = true; return true }
}

/// The audio engine of stage M1: plays one stream at a time with AVPlayer. It knows nothing about SoundCloud:
/// the stream address comes from a `source` closure that is asked again for every attempt (a signed address
/// can expire, so a retry asks for a fresh one). Every load gets a generation number; a late answer of an
/// older load is dropped, so quickly choosing another track never plays the wrong one.
/// A "soundquar-widget:" address is opened in SoundCloud's own embedded player instead (the last part of this class); for
/// everybody outside such a track behaves like any other.
@MainActor
final class NativePlayer: NSObject {
    enum Status: Equatable { case idle, loading, playing, paused, buffering, ended, failed(String) }

    struct Event: Equatable {
        var status: Status
        var position: Double        // seconds
        var duration: Double        // seconds, 0 while unknown
    }

    private(set) var status: Status = .idle { didSet { if status != oldValue { emit() } } }
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var volume: Double = 1
    /// The crossfade's part of the loudness (1: none). The user's volume (`volume`) is not touched by it.
    private(set) var gain: Double = 1
    /// Called on every change of the status and about twice a second while a track plays.
    var onEvent: ((Event) -> Void)?

    private let policy: RetryPolicy
    private let player = AVPlayer()
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private var timeObserver: Any?
    private var itemObservers: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var wantPlaying = true
    private var resumeAt: Double = 0
    private var source: (@MainActor () async throws -> URL)?
    private var pausedAt: Date?                 // when the user paused (to tell a long pause from a short one)
    private var recoveries = 0                  // reloads after a broken or stalled stream, per track
    /// The current track has sounded (reached playing) at least once: 403/404 then mean an expired address.
    private(set) var played = false
    private var resumes: [Date] = []            // the player was paused by the system (an output device change)
    private var watchdog: Task<Void, Never>?
    private let now: () -> Date

    /// The equalizer (Equalizer/): where the filters read their setting, and whether it is on. nil: this player has none.
    var equalizer: EqualizerSound?
    var equalizerOn: @MainActor () -> Bool = { false }
    /// The playing track goes through the filters.
    private(set) var equalized = false { didSet { if equalized != oldValue { onRoute?() } } }
    /// This track came in a way the equalizer cannot touch: it plays as it is.
    private(set) var beyondEqualizer = false { didSet { if beyondEqualizer != oldValue { onRoute?() } } }
    var onRoute: (() -> Void)?
    private let files: OneFile
    private var song: OneFile.Song?
    private var address: URL?                   // of the stream that is open now
    private var opening = false                 // the new item stands at 0 until its place is found: no news from it
    private var jumping = false                 // a file plays on where it was until the new place has come: no news from it either
    private var jumps = 0

    /// SoundCloud's own embedded player, when it plays this track (WidgetPage).
    var widgets: @MainActor (Int) -> WidgetTrack = { WidgetPage.shared.open($0) }
    private var widget: WidgetTrack?
    private var widgetOpen = false              // it is ready for orders
    private var widgetSounds = false            // what it said last: playing or paused
    private var widgetHeardYet = false          // it has really played since it was opened
    private var widgetOrder = 0                 // counts our orders to play and pause
    private var widgetOrderAt = Date.distantPast
    private var widgetAt: (second: Double, when: Date) = (0, .distantPast)     // the last news of its position
    private var widgetJump: (to: Double, when: Date, again: Int)?   // where it was sent, until its news agree
    private var widgetVeiled = false            // silent until it is at the right place
    private var widgetTicks: Task<Void, Never>?
    /// SoundCloud's own player plays this track: no equalizer and no crossfade.
    var embedded: Bool { widget != nil }

    init(policy: RetryPolicy = RetryPolicy(), files: OneFile = .shared, now: @escaping () -> Date = Date.init) {
        self.files = files
        self.policy = policy
        self.now = now
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t) }
        }
    }

    deinit {
        if let o = timeObserver { player.removeTimeObserver(o) }
        song?.close()
        if let w = widget { Task { @MainActor in w.close() } }
    }

    // MARK: Commands

    /// Starts a new track (the old one stops at once). `source` returns the stream address.
    func load(startAt: Double = 0, autoplay: Bool = true, source: @escaping @MainActor () async throws -> URL) {
        recoveries = 0
        played = false
        beyondEqualizer = false
        begin(startAt: startAt, autoplay: autoplay, source: source)
    }

    /// Reloads the current track from where it stands (a stalled or broken stream, an expired address). At most 3 times in a
    /// row; then it fails, and the caller hands the track to the site.
    func recoverFromStall() {
        guard let source, status == .playing || status == .buffering || status == .paused else { return }
        guard recoveries < 3 else { failNow("поток оборвался"); return }
        recoveries += 1
        begin(startAt: position, autoplay: wantPlaying, source: source)
    }

    private func failNow(_ why: String) {
        generation += 1
        loadTask?.cancel(); watchdog?.cancel()
        dropItem()
        status = .failed(why)
    }

    private func begin(startAt: Double, autoplay: Bool, source: @escaping @MainActor () async throws -> URL) {
        self.source = source
        pausedAt = nil
        generation += 1
        let gen = generation
        loadTask?.cancel()
        dropItem()
        wantPlaying = autoplay
        resumeAt = max(0, startAt)
        position = resumeAt
        duration = 0
        status = .loading
        loadTask = Task { @MainActor [weak self] in await self?.attempts(gen, source) }
        armStart(gen)
    }

    private func armStart(_ gen: Int) {
        watchdog?.cancel()
        let limit = policy.startTimeout
        watchdog = Task { @MainActor [weak self] in            // nothing started in time: give up (no silent hang)
            try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
            guard let self, !Task.isCancelled, gen == self.generation, self.status == .loading else { return }
            self.failNow("не начал играть за \(Int(limit)) с")
        }
    }

    func play() {
        wantPlaying = true
        guard player.currentItem != nil || widget != nil else { return }
        if let at = pausedAt, status == .paused, let source, now().timeIntervalSince(at) > policy.staleAfter {
            begin(startAt: position, autoplay: true, source: source)      // a long pause: the address may have expired
            return
        }
        if status == .ended, wantsRoute, let source {                      // the equalizer was turned on after the end
            begin(startAt: 0, autoplay: true, source: source)
            return
        }
        pausedAt = nil
        if widget != nil { playWidget(); return }
        if status == .ended { position = 0; song?.heard(0); player.seek(to: .zero) }      // play again from the start
        player.play()
        if status == .paused || status == .ended { played = true; status = .playing }
    }

    func pause() {
        wantPlaying = false
        player.pause()
        if widgetOpen {
            orderWidget(play: false)
            if status == .loading { status = .paused }          // it had been started, but was not heard yet
        }
        if status == .playing || status == .buffering { pausedAt = pausedAt ?? now(); status = .paused }
    }

    func stop() {
        played = false
        generation += 1
        loadTask?.cancel(); watchdog?.cancel()
        source = nil; pausedAt = nil
        dropItem()
        position = 0; duration = 0
        gain = 1; player.volume = Float(volume)
        status = .idle
    }

    /// Jumps to `seconds` (clamped to the track). Works while paused as well.
    func seek(to seconds: Double) {
        let t = duration > 0 ? min(max(0, seconds), duration) : max(0, seconds)
        position = t
        resumeAt = t
        song?.heard(t)
        if widgetOpen { sendWidget(to: t) }
        guard player.currentItem != nil else { emit(); return }
        jumps += 1
        jumping = song != nil
        let jump = jumps
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in if let self, jump == self.jumps { self.jumping = false } }
        }
        emit()
    }

    func setVolume(_ v: Double) {
        volume = min(max(0, v), 1)
        player.volume = Float(volume * gain)
        if !widgetVeiled { widget?.setVolume(volume * gain) }
    }

    /// The loudness of a crossfade, 0...1, on top of the volume.
    func setGain(_ g: Double) {
        gain = g.isFinite ? min(max(0, g), 1) : 1
        player.volume = Float(volume * gain)
        if !widgetVeiled { widget?.setVolume(volume * gain) }
    }

    /// Where the stream really is now (between the half-second ticks): the clock of a crossfade.
    var currentSeconds: Double {
        if widget != nil { return widgetSecond }
        let s = player.currentTime().seconds
        return s.isFinite ? max(0, s) : position
    }

    /// AVPlayer is making sound (or trying to): for the self-test.
    var isRunning: Bool { widget != nil ? widgetSounds : player.currentItem != nil && player.rate != 0 }
    /// What AVPlayer really plays at: volume x gain (for the self-test).
    var outputLevel: Double { Double(player.volume) }

    // MARK: The equalizer

    /// The equalizer is on, and the open track does not go through it although it could.
    private var wantsRoute: Bool { equalizer != nil && equalizerOn() && !equalized && !beyondEqualizer }

    /// The equalizer was turned on in the middle of a track: the track goes on from the same place through the filters. The old
    /// sound plays until the new one can be opened. (Turning it off needs nothing: the filters then let everything through.)
    func reroute() {
        guard wantsRoute, let source, player.currentItem != nil, status == .playing || status == .buffering || status == .paused else { return }
        guard let address else { begin(startAt: position, autoplay: wantPlaying, source: source); return }
        generation += 1
        let gen = generation
        loadTask?.cancel(); watchdog?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let ready = try? await self.material(address, from: self.position)
            guard gen == self.generation, !Task.isCancelled else { ready?.song?.close(); return }
            let at = self.currentSeconds
            self.resumeAt = abs(at - self.position) < 1 ? at : self.position      // a jump that is still on its way counts
            if let ready, await self.open(ready, gen) { return }
            guard gen == self.generation, !Task.isCancelled else { return }
            self.begin(startAt: self.resumeAt, autoplay: self.wantPlaying, source: source)
        }
    }

    /// What AVPlayer opens: the stream itself, or, for the equalizer, a file made of it.
    private func material(_ url: URL, from second: Double) async throws -> (item: AVPlayerItem, song: OneFile.Song?) {
        guard equalizer != nil, equalizerOn(), !beyondEqualizer, url.pathExtension.lowercased() == "m3u8" else { return (AVPlayerItem(url: Net.stream(url)), nil) }
        do {
            let s = try await files.open(url, from: second)
            return (AVPlayerItem(url: s.url), s)
        } catch OneFile.Trouble.unfit {
            beyondEqualizer = true
            return (AVPlayerItem(url: Net.stream(url)), nil)
        }
    }

    // MARK: Loading

    private func attempts(_ gen: Int, _ source: @escaping @MainActor () async throws -> URL) async {
        var attempt = 0
        var lastError = "неизвестная ошибка"
        while let wait = policy.delay(before: attempt) {
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard gen == generation, !Task.isCancelled else { return }
            do {
                let url = try await source()
                guard gen == generation, !Task.isCancelled else { return }
                if let id = WidgetAddress.track(url) {
                    if try await openWidget(id, gen) { return }
                    lastError = "плеер SoundCloud не открылся"
                    attempt += 1
                    continue
                }
                let ready = try await material(url, from: resumeAt)
                guard gen == generation, !Task.isCancelled else { ready.song?.close(); return }
                address = url
                if await open(ready, gen) { return }        // opened and ready
                // the file did not open though its pieces came: the next try takes the stream itself, without the equalizer
                if gen == generation, let song = ready.song, song.broken == nil { beyondEqualizer = true }
                lastError = "поток не открылся"
            } catch {
                guard gen == generation, !Task.isCancelled else { return }
                lastError = error is OneFile.Trouble ? "поток не открылся" : PlayFailure.reason(error)
                // retrying cannot help; but a track that already played and now gets 403/404 has an expired address: retry
                if (error as? PermanentFailing)?.isPermanent == true, !(played && PlayFailure.isExpiredAddress(error)) { break }
            }
            attempt += 1
        }
        guard gen == generation else { return }
        status = .failed(lastError)
    }

    /// Opens one stream and waits until AVPlayer says it is ready or has failed.
    private func open(_ ready: (item: AVPlayerItem, song: OneFile.Song?), _ gen: Int) async -> Bool {
        let item = ready.item
        dropItem()
        opening = true
        song = ready.song
        player.replaceCurrentItem(with: item)
        player.volume = Float(volume * gain)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, gen == self.generation else { return }
                if self.song != nil, self.duration - self.position > 3 || self.duration == 0 {      // no end at all: AVPlayer gave the file up
                    self.beyondEqualizer = self.beyondEqualizer || self.song?.broken == nil
                    self.recoverFromStall()
                    return
                }
                self.position = self.duration
                self.status = .ended
            }
        }
        let ready: Bool = await withCheckedContinuation { cont in
            let once = Once()           // KVO may answer on any thread; only the first answer counts
            let finish = { (ok: Bool) in if once.first() { cont.resume(returning: ok) } }
            let obs = item.observe(\.status, options: [.initial, .new]) { it, _ in
                if it.status == .readyToPlay { finish(true) } else if it.status == .failed { finish(false) }
            }
            itemObservers.append(obs)
            // Do not wait for ever for a stream that neither opens nor fails.
            let limit = policy.openTimeout
            Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000)); finish(false) }
        }
        guard gen == generation else { return true }        // a newer load took over: this one is no longer ours
        guard ready else { return false }
        let d = item.duration.seconds
        if d.isFinite, d > 0 { duration = d }
        if let sound = equalizer, equalizerOn() || song != nil, !beyondEqualizer {
            // a file has a track to put the filters on, an HLS stream has none
            if let t = try? await item.asset.loadTracks(withMediaType: .audio).first, let mix = EqualizerTap.mix(t, sound) {
                guard gen == generation else { return true }
                item.audioMix = mix
                equalized = true
            } else {
                guard gen == generation else { return true }
                beyondEqualizer = true
            }
        }
        song?.heard(resumeAt)
        if resumeAt > 0 { await player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        guard gen == generation else { return true }
        opening = false
        itemObservers.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            MainActor.assumeIsolated { self?.timeControlChanged(p.timeControlStatus, gen) }
        })
        // the stream breaks after it opened (an address that expired, a lost connection): load it again from here
        itemObservers.append(item.observe(\.status, options: [.new]) { [weak self] it, _ in
            if it.status == .failed { Task { @MainActor in if let self, gen == self.generation { self.recoverFromStall() } } }
        })
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, gen == self.generation { self.recoverFromStall() } }
        }
        if wantPlaying { player.play(); played = true; status = .playing } else { status = .paused }
        return true
    }

    private func timeControlChanged(_ tc: AVPlayer.TimeControlStatus, _ gen: Int) {
        guard gen == generation, wantPlaying else { return }
        if tc == .waitingToPlayAtSpecifiedRate, status == .playing {
            status = .buffering
            if !lostHere() { armStall(gen) }
        } else if tc == .playing, status == .buffering { status = .playing }
        else if tc == .paused, status == .playing || status == .buffering { resumeSoon(gen) }
    }

    /// The default output device changed (headphones, another sample rate). AVPlayer moves to the new device by itself;
    /// should it stop on the way, it is started again.
    func outputDeviceChanged() {
        guard wantPlaying, status == .playing || status == .buffering else { return }
        resumeSoon(generation)
    }

    /// The player stopped although the user did not pause and the track has not ended (the system paused it, for
    /// example on an output device change): play again a moment later. At most 3 times in 10 seconds.
    private func resumeSoon(_ gen: Int) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, gen == self.generation, self.wantPlaying, self.status == .playing || self.status == .buffering,
                  self.player.currentItem != nil, self.player.timeControlStatus == .paused else { return }
            let at = self.player.currentTime().seconds
            if self.duration > 0, at.isFinite, at >= self.duration - 0.5 { return }       // the end: not a stop
            let now = self.now()
            self.resumes = self.resumes.filter { now.timeIntervalSince($0) < 10 }
            guard self.resumes.count < 3 else { return }
            self.resumes.append(now)
            self.player.play()
        }
    }

    /// Tests: the system pauses the player behind the app's back.
    func pauseBehindTheBack() { player.pause() }

    /// Buffering that goes nowhere for `stallTimeout` seconds: load the track again from here.
    private func armStall(_ gen: Int) {
        let at = position
        watchdog?.cancel()
        let limit = policy.stallTimeout
        watchdog = Task { @MainActor [weak self] in
            let end = Date(timeIntervalSinceNow: limit)
            repeat {
                try? await Task.sleep(nanoseconds: UInt64(min(limit, 0.5) * 1_000_000_000))
                guard let self, !Task.isCancelled, gen == self.generation, self.status == .buffering else { return }
                if self.lostHere() { return }
            } while Date() < end
            guard let self, abs(self.position - at) < 0.2 else { return }
            self.recoverFromStall()
        }
    }

    private func dropItem() {
        itemObservers.forEach { $0.invalidate() }
        itemObservers.removeAll()
        if let e = endObserver { NotificationCenter.default.removeObserver(e); endObserver = nil }
        if let f = failObserver { NotificationCenter.default.removeObserver(f); failObserver = nil }
        player.pause()
        widgetTicks?.cancel()
        widget?.close()
        widget = nil
        widgetOpen = false; widgetSounds = false; widgetHeardYet = false; widgetJump = nil; widgetVeiled = false
        player.replaceCurrentItem(with: nil)
        song?.close()
        song = nil
        jumping = false
        jumps += 1
        equalized = false
    }

    /// The sound at this place will not come, and the app knows it already: opens the track anew (true), with a fresh address or
    /// without the equalizer.
    private func lostHere() -> Bool {
        guard let why = song?.lost(at: position) else { return false }
        if why == .unfit { beyondEqualizer = true }
        recoverFromStall()
        return true
    }

    private func tick(_ t: CMTime) {
        guard player.currentItem != nil, !opening, status == .playing || status == .buffering else { return }
        let s = t.seconds
        if s.isFinite, !jumping { position = s; song?.heard(s) }
        if lostHere() { return }
        if recoveries > 0, s.isFinite, s - resumeAt > 30 { recoveries = 0 }
        if duration == 0, let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        emit()
    }

    private func emit() { onEvent?(Event(status: status, position: position, duration: duration)) }

    // MARK: SoundCloud's own player

    /// Opens the track there and waits until it can be started. False: worth another try.
    private func openWidget(_ id: Int, _ gen: Int) async throws -> Bool {
        dropItem()
        beyondEqualizer = true
        let w = widgets(id)
        widget = w
        w.setVolume(volume * gain)
        let limit = policy.openTimeout
        let answer: WidgetEvent = await withCheckedContinuation { cont in
            let once = Once()
            let finish = { (e: WidgetEvent) in if once.first() { cont.resume(returning: e) } }
            w.onEvent = { e in
                switch e { case .ready, .refused, .lost: finish(e); default: break }
            }
            Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000)); finish(.lost) }
        }
        guard gen == generation else { return true }        // a newer load took over (and closed this one)
        guard case .ready(let seconds) = answer else {
            dropItem()
            if answer == .refused { throw StreamError.refused }
            return false
        }
        if seconds > 0 { duration = seconds }
        widgetOpen = true
        widgetAt = (resumeAt, Date())
        w.onEvent = { [weak self] e in self?.widgetSaid(e, gen) }
        if resumeAt > 0 { sendWidget(to: resumeAt) }
        widgetTicks = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let left = self.duration > 0 && self.status == .playing ? self.duration - self.widgetSecond : 1
                try? await Task.sleep(nanoseconds: UInt64(min(0.5, max(0.02, left)) * 1_000_000_000))
                guard !Task.isCancelled, gen == self.generation else { return }
                self.widgetTick(gen)
            }
        }
        if wantPlaying { orderWidget(play: true) } else { status = .paused }      // "playing" once it is heard
        return true
    }

    /// A jump. One given before the first sound sometimes gets lost in there and the track starts from the beginning: it stays
    /// silent until it is where it should be (`widgetHeard`).
    private func sendWidget(to second: Double) {
        widgetAt = (second, Date())
        widgetJump = (second, Date(), 0)
        if !widgetHeardYet, second > 3, !widgetVeiled { widgetVeiled = true; widget?.setVolume(0) }
        widget?.seek(to: second)
    }

    private func orderWidget(play: Bool) {
        widgetOrder += 1
        widgetOrderAt = Date()
        if play { widget?.play() } else { widget?.pause() }
    }

    private func playWidget() {
        guard widgetOpen else { return }                    // still opening: it starts by itself then
        if status == .ended {                               // it goes back to the start by itself, unless it was moved since
            if widgetJump != nil { widget?.seek(to: 0) }
            position = 0; resumeAt = 0
            widgetJump = (0, Date(), 0)                        // news of the end may still be on its way
        }
        widgetAt = (position, Date())
        orderWidget(play: true)
        guard status == .paused || status == .ended else { return }
        if widgetHeardYet { status = .playing } else { status = .loading; armStart(generation) }
    }

    private func widgetSaid(_ e: WidgetEvent, _ gen: Int) {
        guard gen == generation, widget != nil else { return }
        switch e {
        case .ready: break
        case .refused, .lost:
            if played { recoverFromStall() } else { failNow(e == .refused ? PlayFailure.reason(StreamError.refused) : "плеер SoundCloud закрылся") }
        case .playing(let s):
            widgetSounds = true
            if !wantPlaying { settleWidget(gen) } else { widgetHeard(s) }
        case .paused:
            widgetSounds = false
            if wantPlaying { settleWidget(gen) }
        case .at(let s): widgetHeard(s)
        case .ended(let s):
            widgetSounds = false
            guard status != .ended else { return }
            if duration > 0, s < duration - 5 { recoverFromStall(); return }                      // no end at all: it gave up
            if duration > 20, position < duration - 10 { settleWidget(gen); return }              // the end of the round before
            position = duration
            status = .ended
        }
    }

    private func widgetHeard(_ s: Double) {
        if let j = widgetJump {
            let age = Date().timeIntervalSince(j.when)
            if abs(s - j.to) <= 3 {
                if age > 2 { widgetJump = nil }
            } else if age < 0.7 {
                return                                      // news from before the jump
            } else if j.again < 3 {                         // the jump got lost
                widgetJump = (j.to, Date(), j.again + 1)
                widgetAt = (j.to, Date())
                widget?.seek(to: j.to)
                return
            } else { widgetJump = nil }
        }
        let moved = abs(s - widgetAt.second) > 0.01         // it says "playing" before there is any sound
        widgetAt = (s, moved ? Date() : widgetAt.when)
        guard moved, wantPlaying, status != .ended else { return }
        position = s
        widgetHeardYet = true
        if widgetVeiled { widgetVeiled = false; widget?.setVolume(volume * gain) }
        if recoveries > 0, s - resumeAt > 30 { recoveries = 0 }
        if status == .loading || status == .buffering { played = true; status = .playing }
    }

    /// Where it is now: the last news and the time since.
    private var widgetSecond: Double {
        guard status == .playing else { return position }
        let s = widgetAt.second + min(3, max(0, Date().timeIntervalSince(widgetAt.when)))
        return duration > 0 ? min(s, duration) : s
    }

    private func widgetTick(_ gen: Int) {
        guard status == .playing else { return }
        let quiet = Date().timeIntervalSince(widgetAt.when)
        if quiet > 4 { status = .buffering; armStall(gen); return }
        if quiet > 1.2 { widget?.ask() }                    // a page nobody sees is slow to speak up by itself
        position = widgetSecond
        // and very slow at the end (over three seconds of silence): the end is known here
        if duration > 0, position >= duration - 0.05, quiet < 3 {
            orderWidget(play: false)
            widget?.seek(to: 0)
            position = duration
            status = .ended
            return
        }
        emit()
    }

    /// It plays although it should be paused, or the other way round. Right after an order of ours the order was lost on the
    /// way: it is given again. Later somebody else pressed (a media key that reached WebKit): the app follows.
    private func settleWidget(_ gen: Int) {
        let order = widgetOrder
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, gen == self.generation, order == self.widgetOrder, let w = self.widget, self.status != .ended,
                  self.widgetSounds != self.wantPlaying else { return }
            if Date().timeIntervalSince(self.widgetOrderAt) < 3 {
                if self.wantPlaying { w.play() } else { w.pause() }
                self.settleWidget(gen)
            } else if self.status != .loading {
                self.wantPlaying = self.widgetSounds
                self.widgetAt = (self.position, Date())
                self.pausedAt = self.wantPlaying ? nil : self.now()
                self.status = self.wantPlaying ? .playing : .paused
            }
        }
    }
}
