import Foundation

/// The app's own player as one piece (stage M4): the queue, the audio engine and the story of a track
/// (start, play-history report, next track at the end, giving up). It produces the same `TrackState` the site
/// player does, so the player bar, Now Playing, Discord and the live background need no changes.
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
    /// The app could not play this track itself (no full stream, network): let the site's player take it.
    var onFallback: ((Track) -> Void)?
    /// A short message for the user (a like that failed).
    var onNotice: ((String) -> Void)?

    /// True while the app (not the site) owns the playing track.
    private(set) var active = false
    private(set) var state = TrackState()
    private(set) var queue = PlayQueue()

    private let player: NativePlayer
    private let resolve: @MainActor (Track) async throws -> URL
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

    init(policy: RetryPolicy = RetryPolicy(),
         resolve: @escaping @MainActor (Track) async throws -> URL,
         report: @escaping @MainActor (Track) -> Void,
         more: (@MainActor (Track) async -> [Track])? = nil,
         likes: LikeBackend? = nil) {
        player = NativePlayer(policy: policy)
        self.resolve = resolve
        self.report = report
        self.more = more
        self.likes = likes
        player.onEvent = { [weak self] e in self?.handle(e) }
    }

    // MARK: Commands

    /// Plays `track` and, after it, the rest of `list`.
    func start(_ t: Track, in list: [Track], shuffle: Bool) {
        cancelMore()
        queue.set(list.contains { $0.id == t.id } ? list : [t] + list, start: t.id, shuffle: shuffle)
        active = true
        begin(queue.current ?? t, skipping: false)
    }

    /// More tracks for the end of the queue (the rest of a playlist that is still loading). Nothing plays twice.
    func append(_ list: [Track]) {
        guard active else { return }
        queue.append(list)
    }

    func play() { guard active else { return }; cancelMore(); player.play(); if !state.playing { state.playing = true; onState?(state) } }
    func pause() { guard active else { return }; player.pause(); if state.playing { state.playing = false; onState?(state) } }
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
        case .restart: player.seek(to: 0); player.play(); state.position = 0; state.playing = true; onState?(state)
        case .track(let t): begin(t, skipping: true)
        case .none: break
        }
    }

    func seek(toFraction f: Double) {
        guard active, state.duration > 0 else { return }
        cancelMore()
        let t = min(1, max(0, f)) * state.duration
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

    func setVolume(_ v: Double) { player.setVolume(v) }

    /// Stops the sound and hands the player bar back (to the site's player). Publishes nothing.
    func deactivate() {
        cancelMore()
        active = false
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
            self.queue.append(got)
            if let n = self.queue.next() { self.begin(n, skipping: true) }
            else if self.state.skipping { self.state.skipping = false; self.onState?(self.state) }
        }
    }

    private func begin(_ t: Track, skipping: Bool) {
        cancelMore()
        track = t
        reported = nil
        var s = TrackState()
        s.title = t.title
        s.artist = t.artist
        s.artworkURL = Artwork.sized(t.artworkURL, "t500x500")
        s.trackURL = t.permalinkURL
        s.duration = t.durationMs / 1000
        s.playing = true
        s.canShuffle = true
        s.shuffle = queue.shuffle
        s.canLike = likes != nil           // the heart writes the like to the account itself (step N3)
        s.skipping = skipping
        state = s
        onState?(s)
        refreshLiked(t)
        let resolve = self.resolve
        player.load { try await resolve(t) }
    }

    private func handle(_ e: NativePlayer.Event) {
        guard active, let t = track else { return }
        var s = state
        if e.duration > 0 { s.duration = e.duration }
        switch e.status {
        case .playing:
            s.playing = true; s.skipping = moreLoading        // still waiting for the next tracks: keep showing it
            s.position = e.position
            if reported != t.id { reported = t.id; report(t) }       // the site does the same when a track starts
        case .buffering, .loading:
            s.position = e.position
        case .paused:
            s.playing = false; s.position = e.position
        case .ended:
            if let n = queue.next() { begin(n, skipping: true); return }
            s.playing = false; s.position = s.duration                // end of the queue: stay on the last track
            if more != nil, !moreLoading { continueAfterEnd(of: t) }
        case .failed:
            active = false
            player.stop()
            onFallback?(t)
            return
        case .idle:
            return
        }
        guard s != state else { return }
        state = s
        onState?(s)
    }
}
