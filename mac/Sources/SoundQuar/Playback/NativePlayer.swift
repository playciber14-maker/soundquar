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

    init(policy: RetryPolicy = RetryPolicy(), now: @escaping () -> Date = Date.init) {
        self.policy = policy
        self.now = now
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t) }
        }
    }

    deinit { if let o = timeObserver { player.removeTimeObserver(o) } }

    // MARK: Commands

    /// Starts a new track (the old one stops at once). `source` returns the stream address.
    func load(startAt: Double = 0, autoplay: Bool = true, source: @escaping @MainActor () async throws -> URL) {
        recoveries = 0
        played = false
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
        guard player.currentItem != nil else { return }
        if let at = pausedAt, status == .paused, let source, now().timeIntervalSince(at) > policy.staleAfter {
            begin(startAt: position, autoplay: true, source: source)      // a long pause: the address may have expired
            return
        }
        pausedAt = nil
        if status == .ended { position = 0; player.seek(to: .zero) }      // play again from the start
        player.play()
        if status == .paused || status == .ended { played = true; status = .playing }
    }

    func pause() {
        wantPlaying = false
        player.pause()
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
        guard player.currentItem != nil else { emit(); return }
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        emit()
    }

    func setVolume(_ v: Double) {
        volume = min(max(0, v), 1)
        player.volume = Float(volume * gain)
    }

    /// The loudness of a crossfade, 0...1, on top of the volume.
    func setGain(_ g: Double) {
        gain = g.isFinite ? min(max(0, g), 1) : 1
        player.volume = Float(volume * gain)
    }

    /// Where the stream really is now (between the half-second ticks): the clock of a crossfade.
    var currentSeconds: Double {
        let s = player.currentTime().seconds
        return s.isFinite ? max(0, s) : position
    }

    /// AVPlayer is making sound (or trying to): for the self-test.
    var isRunning: Bool { player.currentItem != nil && player.rate != 0 }
    /// What AVPlayer really plays at: volume x gain (for the self-test).
    var outputLevel: Double { Double(player.volume) }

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
                if await open(url, gen) { return }          // opened and ready
                lastError = "поток не открылся"
            } catch {
                guard gen == generation, !Task.isCancelled else { return }
                lastError = PlayFailure.reason(error)
                // retrying cannot help; but a track that already played and now gets 403/404 has an expired address: retry
                if (error as? PermanentFailing)?.isPermanent == true, !(played && PlayFailure.isExpiredAddress(error)) { break }
            }
            attempt += 1
        }
        guard gen == generation else { return }
        status = .failed(lastError)
    }

    /// Opens one stream and waits until AVPlayer says it is ready or has failed.
    private func open(_ url: URL, _ gen: Int) async -> Bool {
        let item = AVPlayerItem(url: Net.stream(url))
        dropItem()
        player.replaceCurrentItem(with: item)
        player.volume = Float(volume * gain)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, gen == self.generation else { return }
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
        if resumeAt > 0 { await player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
        guard gen == generation else { return true }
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
        if tc == .waitingToPlayAtSpecifiedRate, status == .playing { status = .buffering; armStall(gen) }
        else if tc == .playing, status == .buffering { status = .playing }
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
            try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
            guard let self, !Task.isCancelled, gen == self.generation, self.status == .buffering, abs(self.position - at) < 0.2 else { return }
            self.recoverFromStall()
        }
    }

    private func dropItem() {
        itemObservers.forEach { $0.invalidate() }
        itemObservers.removeAll()
        if let e = endObserver { NotificationCenter.default.removeObserver(e); endObserver = nil }
        if let f = failObserver { NotificationCenter.default.removeObserver(f); failObserver = nil }
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func tick(_ t: CMTime) {
        guard player.currentItem != nil, status == .playing || status == .buffering else { return }
        let s = t.seconds
        if s.isFinite { position = s }
        if recoveries > 0, s.isFinite, s - resumeAt > 30 { recoveries = 0 }
        if duration == 0, let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
        emit()
    }

    private func emit() { onEvent?(Event(status: status, position: position, duration: duration)) }
}
