import Foundation

/// The app's own player as one piece (stage M4; the only player since 0.8.0): the queue, the audio engine and the story
/// of a track (start, play-history report, next track at the end, skipping a track that cannot be played). It produces the
/// `TrackState` the player bar, Now Playing, Discord and the live background show.
///
/// It does not know about WebKit or SoundCloud's API: the stream address and the play report are handed in,
/// which also makes it testable with files.
/// What the like button needs: whether a track is liked (nil: not known), and writing a like or unlike (throws on failure).
struct LikeBackend {
    var isLiked: @MainActor (Int) async -> Bool?
    var set: @MainActor (Track, Bool) async throws -> Void
}

@MainActor
final class NativePlayback {
    /// Every change of what the player bar shows (about twice a second while playing).
    var onState: ((TrackState) -> Void)?
    /// A short message for the user (a like that failed, a skipped track, a Go+ preview).
    var onNotice: ((String) -> Void)?
    /// How one track takes the place of another, for the views that show it as a wave. Told before `onState`.
    var onFlow: ((TrackFlow.Signal) -> Void)?
    /// The track that will most likely come next: its cover and waveform can be fetched in time.
    var onUpcoming: ((Track) -> Void)?
    /// After this many tracks in a row that could not be played the player stops (a playlist of blocked tracks, no internet).
    static let maxSkips = 5

    /// True while the app (not the site) owns the playing track.
    private(set) var active = false
    private(set) var state = TrackState()
    /// The queue; every change of it is told to `onQueue` (the queue screen follows it).
    private(set) var queue = PlayQueue() { didSet { onQueue?() } }
    var onQueue: (() -> Void)?

    /// The player of the current track.
    private var player: NativePlayer
    /// The second player: opens the next track (paused) before a crossfade, then plays the old track out while it fades.
    private var spare: NativePlayer
    /// Seconds of smooth transition between tracks (0: off); read on every tick, so a change of the setting counts at once.
    private let crossfade: @MainActor () -> Double
    private let prepareLead: Double
    /// The next track opened in `spare`: which one, when, whether it is a Go+ preview, whether opening it failed.
    private struct Prepared { var id: Int; var at: Date; var preview = false; var failed = false }
    private var prepared: Prepared?
    /// A crossfade going on: `spare` is the old track fading out, `player` the new one rising.
    private struct Fade { var seconds: Double; var outLength: Double }
    private var fade: Fade?
    private var fadeTask: Task<Void, Never>?
    /// The user sought into the last seconds of this track: it ends without a transition.
    private var fadeBlocked = false
    private let resolve: @MainActor (Track) async throws -> StreamSource
    private let hasOutput: @MainActor () -> Bool
    /// True while the sleep timer waits for the end of the track: when it ends nothing plays on (no next track, no repeat).
    private let stopAtEnd: @MainActor () -> Bool
    private let report: @MainActor (Track) -> Void
    /// What to play after the last track of the queue, given that track (nil: nothing, stop as before).
    private let more: (@MainActor (Track) async -> [Track])?
    private var track: Track?
    private var reported: Int?
    /// Counts what the user did last; a fetch of "more tracks" that comes back after that is dropped.
    private var moreGeneration = 0
    private var moreLoading = false
    private let likes: LikeBackend?
    private var likeBusyId: Int?                // a like for this track is on its way: more presses are ignored
    /// Tracks in a row that could not be played (back to 0 once a track really plays).
    private(set) var skips = 0
    /// The tracks of that row: one of them coming round again (repeat) stops the player instead of failing in a circle.
    private var failedIds = Set<Int>()
    /// Nothing is loaded (stopped after failures or without an output device): Play starts the current track again.
    private(set) var stopped = false
    private var previewNoticed = false          // the Go+ message was shown for the current track

    init(policy: RetryPolicy = RetryPolicy(),
         resolve: @escaping @MainActor (Track) async throws -> StreamSource,
         report: @escaping @MainActor (Track) -> Void,
         more: (@MainActor (Track) async -> [Track])? = nil,
         likes: LikeBackend? = nil,
         hasOutput: @escaping @MainActor () -> Bool = { AudioOutput.hasDevice() },
         crossfade: @escaping @MainActor () -> Double = { 0 },
         prepareLead: Double = Crossfade.prepareLead,
         stopAtEnd: @escaping @MainActor () -> Bool = { false }) {
        player = NativePlayer(policy: policy)
        spare = NativePlayer(policy: policy)
        self.crossfade = crossfade
        self.prepareLead = prepareLead
        self.resolve = resolve
        self.hasOutput = hasOutput
        self.stopAtEnd = stopAtEnd
        self.report = report
        self.more = more
        self.likes = likes
        wire(player)
        wire(spare)
    }

    /// Events of both players come here; only the current one's reach the player bar.
    private func wire(_ p: NativePlayer) {
        p.onEvent = { [weak self, weak p] e in
            guard let self, let p else { return }
            self.event(from: p, e)
        }
    }

    private func event(from p: NativePlayer, _ e: NativePlayer.Event) {
        if p === player { handle(e); return }
        if fade != nil {                       // the old track, fading out: when it ends or breaks, it is just let go
            switch e.status { case .ended, .failed: p.stop(); default: break }
            return
        }
        if case .failed = e.status, prepared != nil { prepared?.failed = true }    // silent: the track will simply end
    }

    // MARK: Commands

    /// Plays `track` and, after it, the rest of `list`.
    func start(_ t: Track, in list: [Track], shuffle: Bool) {
        cancelMore()
        failedIds = []
        queue.set(list.contains { $0.id == t.id } ? list : [t] + list, start: t.id, shuffle: shuffle)
        active = true
        begin(queue.current ?? t, skipping: false)
    }

    /// More tracks for the end of the queue (the rest of a playlist that is still loading). Nothing plays twice.
    func append(_ list: [Track]) {
        guard active else { return }
        queue.append(list)
    }

    func play() {
        guard active else { return }
        cancelMore()
        if stopped, let t = track { begin(t, skipping: false); return }          // stopped after failures: try this track again
        guard hasOutput() else { noOutput(); return }
        player.play()
        if fade != nil { spare.play() }            // in the middle of a crossfade both go on
        if !state.playing { state.playing = true; onState?(state) }
    }
    func pause() {
        guard active else { return }
        player.pause()
        if fade != nil {                           // in the middle of a crossfade both stop, and the picture with them
            spare.pause()
            onFlow?(.at(player.currentSeconds, running: false))
        }
        if state.playing { state.playing = false; onState?(state) }
    }
    /// Drops a request for more tracks that is still on its way (the sleep timer: nothing may start after it).
    func stopContinuing() { cancelMore(); if state.skipping { state.skipping = false; onState?(state) } }
    func toggle() { state.playing ? pause() : play() }

    func next() {
        guard active else { return }
        if let n = queue.next() { begin(n, skipping: true); return }
        guard let t = track, more != nil, !moreLoading else { return }       // end of the queue: go on with related tracks
        if !state.skipping { state.skipping = true; onState?(state) }
        continueAfterEnd(of: t)
    }

    func previous() {
        guard active else { return }
        cancelMore()
        switch queue.previous(position: state.position) {
        case .restart:
            if stopped, let t = track { begin(t, skipping: false); return }
            endFade()
            fadeBlocked = false
            player.seek(to: 0); player.play(); state.position = 0; state.playing = true; onState?(state)
        case .track(let t): begin(t, skipping: true)
        case .none: break
        }
    }

    func seek(toFraction f: Double) {
        guard active, state.duration > 0 else { return }
        cancelMore()
        let t = min(1, max(0, f)) * state.duration
        endFade()                                   // the old track of a crossfade stops, the new one is at full loudness
        fadeBlocked = Crossfade.seekBlocks(seconds: crossfade(), duration: state.duration, to: t)
        if fadeBlocked { dropPrepared() }
        player.seek(to: t)
        state.position = t
        onState?(state)
    }

    func setShuffle(_ on: Bool) {
        queue.setShuffle(on)
        guard active else { return }
        state.shuffle = on
        onState?(state)
    }

    // MARK: Repeat and the queue screen (0.9.1)

    var repeatMode: RepeatMode { queue.repeatMode }

    func setRepeat(_ m: RepeatMode) {
        guard m != queue.repeatMode else { return }
        queue.setRepeat(m)
        guard active else { return }
        state.repeatMode = m
        onState?(state)
    }

    /// "Play next" (`next`) or "Add to queue". With nothing playing the track simply starts. True when it was put in the queue.
    @discardableResult
    func enqueue(_ t: Track, next: Bool) -> Bool {
        guard active, !queue.isEmpty else { start(t, in: [t], shuffle: queue.shuffle); return false }
        return queue.insert(t, next: next)
    }

    /// A click on a place in the queue screen: that track plays now.
    func playQueued(entry id: Int) {
        guard active, id != queue.currentEntry?.id, let t = queue.jump(entry: id) else { return }
        cancelMore()
        begin(t, skipping: true)
    }

    func removeQueued(entry id: Int) { guard active else { return }; queue.remove(entry: id) }
    func moveQueued(from source: IndexSet, to destination: Int) { guard active else { return }; queue.moveUpcoming(from: source, to: destination) }
    /// "Clear next": after the current track nothing of this list plays (repeat of the list plays what has played).
    func clearUpcoming() { guard active else { return }; queue.clearUpcoming() }

    /// Likes or unlikes the current track. The heart changes at once; if the site refuses, it goes back and a message is shown.
    func toggleLike() {
        guard active, let t = track, let likes, likeBusyId != t.id else { return }
        let was = state.liked, want = !was
        likeBusyId = t.id
        state.liked = want
        onState?(state)
        Task { @MainActor [weak self] in
            var failed = false
            do { try await likes.set(t, want) } catch { failed = true }
            guard let self else { return }
            if self.likeBusyId == t.id { self.likeBusyId = nil }
            guard failed else { return }
            if self.active, self.track?.id == t.id { self.state.liked = was; self.onState?(self.state) }
            self.onNotice?(want ? "Не удалось поставить лайк." : "Не удалось убрать лайк.")
        }
    }

    /// Reads whether the new current track is liked and shows it (unless the user already pressed the heart meanwhile).
    private func refreshLiked(_ t: Track) {
        guard let likes else { return }
        Task { @MainActor [weak self] in
            guard let v = await likes.isLiked(t.id), let self else { return }
            guard self.active, self.track?.id == t.id, self.likeBusyId != t.id, self.state.liked != v else { return }
            self.state.liked = v
            self.onState?(self.state)
        }
    }

    func setVolume(_ v: Double) { player.setVolume(v); spare.setVolume(v) }

    /// The equalizer for both players (a transition goes through it on both sides).
    func setEqualizer(_ sound: EqualizerSound, on: @escaping @MainActor () -> Bool) {
        for p in [player, spare] {
            p.equalizer = sound
            p.equalizerOn = on
            p.onRoute = { [weak self] in self?.onEqualizer?() }
        }
    }
    /// The playing track went into the filters, out of them, or cannot go there.
    var onEqualizer: (() -> Void)?
    /// The equalizer is on, but this track cannot go through it.
    var beyondEqualizer: Bool { active && player.beyondEqualizer }
    var equalized: Bool { active && player.equalized }
    /// It was turned on while a track plays.
    func equalizerTurnedOn() {
        guard active else { return }
        if !player.equalized { endFade() }
        dropPrepared()
        player.reroute()
    }

    /// The default output device changed (called by the app's CoreAudio listener).
    func outputDeviceChanged() { player.outputDeviceChanged(); spare.outputDeviceChanged() }

    /// Self-test: a crossfade is going on.
    var crossfading: Bool { fade != nil }
    /// Self-test: the track opened in advance for a crossfade.
    var preparedId: Int? { prepared?.id }
    /// Self-test: the current player and the other one: making sound, what AVPlayer plays at (volume x crossfade).
    var playersForTests: (current: (running: Bool, level: Double), other: (running: Bool, level: Double)) {
        ((player.isRunning, player.outputLevel), (spare.isRunning, spare.outputLevel))
    }

    var otherEqualizedForTests: Bool { spare.equalized }
    /// Tests: a made-up player instead of SoundCloud's.
    func setWidgets(_ w: @escaping @MainActor (Int) -> WidgetTrack) { player.widgets = w; spare.widgets = w }
    /// SoundCloud's own player plays the current track.
    var embedded: Bool { active && player.embedded }

    /// Tests: the system pauses the sound behind the app's back.
    func pauseBehindTheBack() { player.pauseBehindTheBack() }

    /// Tests: the stream broke and is loaded again from where it stood.
    func reloadForTests() { player.recoverFromStall() }

    /// Stops the sound and hands the player bar back (to the site's player). Publishes nothing.
    func deactivate() {
        endFade()
        dropPrepared()
        cancelMore()
        active = false
        stopped = false
        skips = 0
        failedIds = []
        track = nil
        player.stop()
        state = TrackState()
    }

    // MARK: Inside

    private func cancelMore() { moreGeneration += 1; moreLoading = false }

    /// The queue is used up: asks for more tracks after `last` and plays on with the first new one. Dropped when the
    /// user did anything in the meantime (another track, seek, pause/play, a new list) or nothing new came; then the
    /// player simply stays on the last track as before.
    private func continueAfterEnd(of last: Track) {
        guard let more, !moreLoading else { return }
        moreLoading = true
        let generation = moreGeneration
        Task { @MainActor [weak self] in
            let got = await more(last)
            guard let self, self.active, generation == self.moreGeneration else { return }
            self.moreLoading = false
            self.queue.appendRelated(got)
            if let n = self.queue.next() { self.begin(n, skipping: true) }
            else if self.state.skipping { self.state.skipping = false; self.onState?(self.state) }
        }
    }

    private func begin(_ t: Track, skipping: Bool, autoplay: Bool = true) {
        endFade()                                   // Next / Previous / another track: the old sound stops at once
        if let p = prepared, p.id == t.id, !p.failed, spare.embedded, spare.status == .paused,
           Date().timeIntervalSince(p.at) <= Crossfade.preparedTTL, hasOutput() { takePrepared(t, skipping: skipping, autoplay: autoplay); return }
        dropPrepared()
        present(t, skipping: skipping, autoplay: autoplay)
        guard hasOutput() else { noOutput(); return }
        let resolve = self.resolve
        player.load(autoplay: autoplay) { [weak self] in
            let s = try await resolve(t)
            if s.preview { self?.notePreview(t) }
            return s.url
        }
    }

    /// `t` stands ready in SoundCloud's own player: it only has to be started. The old track stops first.
    private func takePrepared(_ t: Track, skipping: Bool, autoplay: Bool) {
        let preview = prepared?.preview ?? false
        prepared = nil
        player.stop()
        swap(&player, &spare)
        present(t, skipping: skipping, autoplay: autoplay, duration: player.duration)
        if preview { notePreview(t) }
        if autoplay { player.play() }
    }

    /// Shows `t` in the player bar, Now Playing and the heart (once per track: a crossfade calls it when it starts).
    private func present(_ t: Track, skipping: Bool, autoplay: Bool, duration: Double = 0) {
        cancelMore()
        if track?.id != t.id { onFlow?(.began(seconds: fade?.seconds ?? 0, tail: fade?.outLength ?? 0)) }
        track = t
        reported = nil
        stopped = false
        previewNoticed = false
        fadeBlocked = false
        var s = TrackState()
        s.title = t.title
        s.artist = t.artist
        s.artworkURL = Artwork.sized(t.artworkURL, "t500x500")
        s.trackURL = t.permalinkURL
        s.duration = duration > 0 ? duration : t.durationMs / 1000
        s.playing = autoplay
        s.canShuffle = true
        s.shuffle = queue.shuffle
        s.repeatMode = queue.repeatMode
        s.canLike = likes != nil           // the heart writes the like to the account itself (step N3)
        s.skipping = skipping
        state = s
        onState?(s)
        onEqualizer?()
        refreshLiked(t)
    }

    // MARK: Crossfade

    /// Twice a second while a track plays: opens the next track in time and starts the transition (`Crossfade`). A track for
    /// SoundCloud's own player is opened in time as well, also without the setting (it takes longer to start); there is no
    /// transition from or into such a track.
    private func considerCrossfade() {
        guard fade == nil, let cur = track else { return }
        let seconds = crossfade(), smooth = seconds >= Double(Crossfade.minSeconds) && !player.embedded
        // repeat of one track (or a round of one): no transition into itself, the track starts again when it ends
        guard let n = queue.peekAdvance(), n.id != cur.id, !stopAtEnd(), smooth || n.locked == true
        else { dropPrepared(); return }
        if let p = prepared, p.id != n.id || Date().timeIntervalSince(p.at) > Crossfade.preparedTTL { dropPrepared() }
        let d = state.duration, pos = state.position
        if prepared == nil, n.locked == true ? d > 0 && d - pos <= prepareLead + (smooth ? seconds : 0)
            : Crossfade.shouldPrepare(seconds: seconds, duration: d, position: pos, hasNext: true, blocked: fadeBlocked, lead: prepareLead) {
            prepare(n)
        }
        let ready = smooth && prepared.map { $0.id == n.id && !$0.failed } == true && spare.status == .paused && !spare.embedded
        guard Crossfade.shouldStart(seconds: seconds, duration: d, position: pos, hasNext: true, nextReady: ready,
                                    playing: state.playing, blocked: fadeBlocked), hasOutput() else { return }
        startCrossfade(n, seconds: seconds, left: d - pos)
    }

    /// Asks for the next track's address and opens it paused in the second player. A failure says nothing: the track ends.
    private func prepare(_ n: Track) {
        prepared = Prepared(id: n.id, at: Date())
        onUpcoming?(n)
        spare.stop()
        let resolve = self.resolve
        spare.load(autoplay: false) { [weak self] in
            let s = try await resolve(n)
            if s.preview { self?.notePreview(n) }
            return s.url
        }
    }

    private func dropPrepared() {
        guard prepared != nil else { return }
        prepared = nil
        if fade == nil { spare.stop() }
    }

    /// The new track starts silent under the end of the old one; from now on the bar shows the new one.
    private func startCrossfade(_ n: Track, seconds: Double, left: Double) {
        guard queue.peekAdvance()?.id == n.id, case .track(let m) = queue.advance(), m.id == n.id else { return }
        let preview = prepared?.preview ?? false
        prepared = nil
        let old = player
        player = spare                              // the new track, opened and waiting
        spare = old                                 // the old one plays on and fades out
        fade = Fade(seconds: seconds, outLength: Crossfade.fadeOutLength(seconds: seconds, left: left))
        present(n, skipping: false, autoplay: true, duration: player.duration)
        if preview { previewNoticed = true; onNotice?("Трек Go+: играет 30-секундный отрывок.") }
        player.setGain(0)
        player.play()
        runFade()
    }

    /// Moves the two loudnesses along the new track's own clock (a pause stops the transition too).
    private func runFade() {
        fadeTask?.cancel()
        fadeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let f = self.fade else { return }
                let elapsed = self.player.currentSeconds
                let g = Crossfade.gains(elapsed: elapsed, seconds: f.seconds, outLength: f.outLength)
                self.player.setGain(g.in)
                self.spare.setGain(g.out)
                self.onFlow?(.at(elapsed, running: self.state.playing))
                if elapsed >= max(f.seconds, f.outLength) { self.endFade(); return }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    /// The transition is over or cut short: the old track stops, the new one is at full loudness.
    private func endFade() {
        fadeTask?.cancel()
        fadeTask = nil
        guard fade != nil else { return }
        fade = nil
        onFlow?(.ended)
        spare.stop()
        player.setGain(1)
    }

    private func notePreview(_ t: Track) {
        if track?.id != t.id { if prepared?.id == t.id { prepared?.preview = true }; return }   // opened in advance
        guard !previewNoticed else { return }
        previewNoticed = true
        onNotice?("Трек Go+: играет 30-секундный отрывок.")
    }

    /// Repeat: the track that just ended plays again from the start in the same player (no new address asked for, no second
    /// player, no new play report).
    private func again() {
        guard hasOutput() else { noOutput(); return }
        endFade()
        dropPrepared()
        fadeBlocked = false
        player.play()                                   // an ended track plays again from 0
        state.position = 0
        state.playing = true
        state.skipping = false
        onState?(state)
    }

    /// Stops where it is: the track stays in the bar, Play starts it again.
    private func stopHere() {
        cancelMore()
        endFade()
        dropPrepared()
        player.stop()
        stopped = true
        state.playing = false
        state.skipping = false
        state.position = 0
        onState?(state)
    }

    private func noOutput() {
        stopHere()
        onNotice?("Нет устройства вывода звука. Подключите наушники или колонки и нажмите «Играть».")
    }

    /// The track cannot be played: tell why and go on with the next one, at most `maxSkips` in a row.
    /// A player that was paused (the sleep timer) loads the next track paused.
    private func skip(_ t: Track, why: String) {
        let keepPlaying = state.playing
        skips += 1
        failedIds.insert(t.id)
        if skips >= Self.maxSkips {
            skips = 0
            failedIds = []
            stopHere()
            onNotice?("Подряд не удалось сыграть \(Self.maxSkips) треков. Проверьте интернет и нажмите «Играть».")
            return
        }
        // the next one (repeat of one track does not hold a broken track; repeat of the list may bring round a failed one: stop)
        if let n = queue.peekNext(), !failedIds.contains(n.id), queue.next() != nil {
            onNotice?("Не удалось сыграть «\(t.title)»: \(why). Включаю следующий.")
            begin(n, skipping: true, autoplay: keepPlaying)
        } else {
            stopHere()
            onNotice?("Не удалось сыграть «\(t.title)»: \(why).")
        }
    }

    private func handle(_ e: NativePlayer.Event) {
        guard active, let t = track else { return }
        var s = state
        if e.duration > 0 { s.duration = e.duration }
        var ticking = false
        switch e.status {
        case .playing:
            ticking = true
            s.playing = true; s.skipping = moreLoading        // still waiting for the next tracks: keep showing it
            s.position = e.position
            skips = 0
            failedIds = []
            if reported != t.id {                             // once per start; a repeat of the same track is not reported again
                reported = t.id
                report(t)
                if let n = queue.peekNext(), n.id != t.id { onUpcoming?(n) }
            }
        case .buffering, .loading:
            s.position = e.position
        case .paused:
            s.playing = false; s.position = e.position
        case .ended:
            // the sleep timer waits for this end: the queue moves on, but nothing plays (the next track waits, paused)
            let hold = stopAtEnd()
            switch queue.advance() {
            case .again: if !hold { again(); return }
            case .track(let n): begin(n, skipping: !hold, autoplay: !hold); return
            case .none: break
            }
            s.playing = false; s.position = s.duration                // end of the queue: stay on the last track
            // similar tracks only without repeat (repeat of the list or of the track comes first)
            if !hold, queue.repeatMode == .off, more != nil, !moreLoading { continueAfterEnd(of: t) }
        case .failed(let why):
            skip(t, why: why)
            return
        case .idle:
            return
        }
        if s != state {
            state = s
            onState?(s)
        }
        if ticking { considerCrossfade() }
    }
}
