import Combine
import Foundation

/// What the sleep timer waits for.
enum SleepMode: Hashable {
    case minutes(Int)
    case endOfTrack
    static let minuteChoices = [15, 30, 45, 60, 90]
}

/// The sleep timer without a clock or a player of its own: it is told the time and what plays, and answers with what to do.
/// At the end the sound fades over `fade` seconds and the player is paused. The volume is brought back only when the pause is
/// confirmed: the site's player is paused by a click on its button, which can fail, and music must not come back loud at night.
struct SleepLogic {
    struct Playback: Equatable {
        var id = ""                     // which track it is
        var position: Double = 0
        var duration: Double = 0        // 0 while unknown
        var playing = false
        var starting = false            // a start is on its way: the music can begin any moment
        var reportedAt = Date.distantPast
    }
    enum Effect: Equatable {
        case gain(Double)               // multiply the user's volume by this
        case pause
        case finished                   // paused, the volume is back
        case stuck                      // the player does not pause: tell the user (the sound stays off, the tries go on)
    }
    enum Phase: Equatable { case idle, running, pausing(tries: Int, since: Date) }

    static let fade: Double = 20
    static let confirmAfter: Double = 2         // the bar shows the wished state for 1.5 s, then the page's real one
    static let quickTries = 3
    static let slowRetry: Double = 10
    /// The end of a track counts as reached this close to it, so the next one does not start.
    static let endSlack: Double = 0.35

    private(set) var phase: Phase = .idle
    private(set) var mode: SleepMode?
    private(set) var gain: Double = 1
    private(set) var remaining: Double?         // nil: not known (a track without a length)
    private var deadline = Date.distantPast
    private var fadeLength = SleepLogic.fade
    private var trackID = ""
    private var last: (now: Date, remaining: Double)?
    private var userChangeUntil = Date.distantPast

    /// Quiet towards the end: the ear hears a square curve as an even fade.
    static func curve(remaining: Double, over length: Double) -> Double {
        guard length > 0 else { return remaining > 0 ? 1 : 0 }
        let x = min(1, max(0, remaining / length))
        return x * x
    }

    /// Seconds left of the track. Reports come once a second, in between the position moves on by itself (2 s at most: a stalled stream stands still).
    static func trackRemaining(_ p: Playback, now: Date) -> Double? {
        guard p.duration > 0 else { return nil }
        let since = p.playing ? min(2, max(0, now.timeIntervalSince(p.reportedAt))) : 0
        return max(0, p.duration - p.position - since)
    }

    /// "42 м", in the last minute "0:45".
    static func label(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded(.up))
        return s > 60 ? "\((s + 59) / 60) м" : String(format: "%d:%02d", s / 60, s % 60)
    }

    var active: Bool { phase != .idle }

    // MARK: Commands

    mutating func start(_ m: SleepMode, now: Date, playback p: Playback) -> [Effect] {
        var out = setGain(1)                    // a running timer is replaced
        self = SleepLogic(gain: gain)
        mode = m
        phase = .running
        trackID = p.id
        if case .minutes(let n) = m { deadline = now.addingTimeInterval(Double(n) * 60) }
        else if let r = Self.trackRemaining(p, now: now) { fadeLength = min(Self.fade, r) }
        out += step(now: now, playback: p)
        return out
    }

    /// Stops the timer; the volume goes back.
    mutating func cancel() -> [Effect] {
        let out = setGain(1)
        self = SleepLogic(gain: gain)
        return out
    }

    /// The user pressed Play or started a track: when the timer is just finishing, it lets go.
    mutating func userPlays() -> [Effect] {
        guard case .pausing = phase else { return [] }
        return cancel()
    }

    /// The user is changing the track (it arrives within `seconds`): "end of track" then means the new one.
    mutating func userChangesTrack(now: Date, within seconds: Double) { userChangeUntil = now.addingTimeInterval(seconds) }

    // MARK: Time

    mutating func step(now: Date, playback p: Playback) -> [Effect] {
        switch phase {
        case .idle: return []
        case .pausing(let tries, let since):
            let waited = now.timeIntervalSince(since)
            guard waited >= Self.confirmAfter else { return [] }
            if !p.playing, !p.starting { return cancel() + [.finished] }
            if tries < Self.quickTries { phase = .pausing(tries: tries + 1, since: now); return [.pause] }
            if tries == Self.quickTries { phase = .pausing(tries: tries + 1, since: now); return [.pause, .stuck] }
            guard waited >= Self.slowRetry else { return [] }
            phase = .pausing(tries: tries + 1, since: now)
            return [.pause]
        case .running:
            guard mode == .endOfTrack else {
                let r = deadline.timeIntervalSince(now)
                remaining = max(0, r)
                if r <= 0 { return finish(now: now) }
                return setGain(Self.curve(remaining: r, over: Self.fade))
            }
            return stepTrack(now: now, p)
        }
    }

    private mutating func stepTrack(now: Date, _ p: Playback) -> [Effect] {
        if p.id != trackID {
            // The track ended by itself while the sound was fading: this was the end the user asked for.
            if gain < 1, now >= userChangeUntil { return finish(now: now) }
            trackID = p.id
            userChangeUntil = .distantPast
            fadeLength = 0                                   // taken anew below
            last = nil
        }
        guard let r = Self.trackRemaining(p, now: now) else { remaining = nil; return [] }
        remaining = r
        if r <= Self.endSlack { return finish(now: now) }
        // Farther from the end than the fade (a new track, a seek back): the full fade again. Sought forward into the
        // last seconds: what is left is the fade, so the sound does not drop at once.
        if r > fadeLength { fadeLength = min(Self.fade, r) }
        else if gain >= 1, let l = last, l.remaining - r > now.timeIntervalSince(l.now) + 3 { fadeLength = r }
        last = (now, r)
        return setGain(Self.curve(remaining: r, over: fadeLength))
    }

    private mutating func finish(now: Date) -> [Effect] {
        remaining = 0
        phase = .pausing(tries: 1, since: now)
        return setGain(0) + [.pause]
    }

    private mutating func setGain(_ g: Double) -> [Effect] {
        guard g != gain else { return [] }
        gain = g
        return [.gain(g)]
    }

    init() {}
    private init(gain: Double) { self.gain = gain }
}

/// The running sleep timer: ticks `SleepLogic` four times a second while it is on (not at all otherwise) and publishes the
/// time left as a short text, so the player bar redraws once a minute and not on every tick.
@MainActor
final class SleepTimer: ObservableObject {
    @Published private(set) var mode: SleepMode?
    @Published private(set) var label: String?

    /// Handed in by the player.
    var playback: () -> SleepLogic.Playback = { .init() }
    var perform: (SleepLogic.Effect) -> Void = { _ in }
    /// The self-test sets its own clock and calls `tick` itself.
    var now: () -> Date = Date.init
    var ticksByItself = true

    private var logic = SleepLogic()
    private var timer: Timer?

    var canEndWithTrack: Bool { let p = playback(); return !p.id.isEmpty && p.duration > 0 }

    func start(_ m: SleepMode) {
        if m == .endOfTrack, !canEndWithTrack { return }
        apply(logic.start(m, now: now(), playback: playback()))
    }
    func cancel() { apply(logic.cancel()) }
    func userPlays() { apply(logic.userPlays()) }
    func userChangesTrack(within seconds: Double) { logic.userChangesTrack(now: now(), within: seconds) }
    func tick() { apply(logic.step(now: now(), playback: playback())) }

    private func apply(_ effects: [SleepLogic.Effect]) {
        effects.forEach(perform)
        if mode != logic.mode { mode = logic.mode }
        let text = logic.active ? logic.remaining.map(SleepLogic.label) ?? "…" : nil
        if label != text { label = text }
        if logic.active, timer == nil, ticksByItself {
            let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            t.tolerance = 0.05
            RunLoop.main.add(t, forMode: .common)            // also while a menu is open
            timer = t
        } else if !logic.active { timer?.invalidate(); timer = nil }
    }
}
