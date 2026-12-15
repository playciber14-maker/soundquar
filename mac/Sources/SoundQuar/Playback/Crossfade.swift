import Foundation

/// The smooth transition between tracks (a crossfade, a setting since 0.8.0 on the Mac; on Windows since 0.7.3): the rules
/// only, with no player inside, so they can be tested. `NativePlayback` asks them twice a second while a track plays.
///
/// Near the end of a track the next one is opened, paused, in a second player; `seconds` before the end it starts silent and
/// rises while the old one falls (equal power, so the loudness does not dip). When anything is not right (the setting is off,
/// the track is short or the last one, the next one is not open yet, the user sought into the end) the track simply ends.
enum Crossfade {
    static let minSeconds = 1
    static let maxSeconds = 12
    /// What the switch in the settings turns on.
    static let defaultSeconds = 5
    /// The next track is asked for and opened this long before the transition is due.
    static let prepareLead: Double = 20
    /// An opened next track older than this is not trusted (its signed address may have expired).
    static let preparedTTL: Double = 300
    /// Closer to the end than this the track just ends (the old one would be cut off at once).
    static let lastMoment: Double = 0.3
    /// The least the old track is faded over when it has almost nothing left.
    static let minFadeOut: Double = 0.3

    /// The stored setting: 0 = off (also for nothing stored or nonsense), otherwise 1...12 seconds.
    static func stored(_ value: Any?) -> Int {
        guard let n = (value as? NSNumber)?.doubleValue, n.isFinite, n >= Double(minSeconds) else { return 0 }
        return min(maxSeconds, Int(n.rounded()))
    }

    /// What is written: 0 or 1...12.
    static func clamp(_ seconds: Int) -> Int { seconds < minSeconds ? 0 : min(maxSeconds, seconds) }

    /// The transition seconds the player uses: none while the sleep timer waits for the end of the track (it pauses at the
    /// real end, before the next track can start).
    static func effective(setting: Int, sleepMode: SleepMode?) -> Double {
        sleepMode == .endOfTrack ? 0 : Double(clamp(setting))
    }

    /// This track can end with a transition at all.
    static func fits(seconds: Double, duration: Double, hasNext: Bool) -> Bool {
        seconds >= Double(minSeconds) && hasNext && duration > 0 && duration >= seconds * 2
    }

    /// Time to open the next track (paused) in the second player.
    static func shouldPrepare(seconds: Double, duration: Double, position: Double, hasNext: Bool, blocked: Bool,
                              lead: Double = prepareLead) -> Bool {
        guard fits(seconds: seconds, duration: duration, hasNext: hasNext), !blocked else { return false }
        return duration - position <= seconds + lead
    }

    /// Time to start the transition.
    static func shouldStart(seconds: Double, duration: Double, position: Double, hasNext: Bool, nextReady: Bool,
                            playing: Bool, blocked: Bool) -> Bool {
        guard fits(seconds: seconds, duration: duration, hasNext: hasNext), nextReady, playing, !blocked else { return false }
        let left = duration - position
        return left <= seconds && left >= lastMoment
    }

    /// A seek to `position` that lands in the last seconds: this track ends without a transition (the user chose the place).
    static func seekBlocks(seconds: Double, duration: Double, to position: Double) -> Bool {
        seconds >= Double(minSeconds) && duration > 0 && duration - position < seconds + 1
    }

    /// How long the old track is faded over: the transition, or what it has left.
    static func fadeOutLength(seconds: Double, left: Double) -> Double { max(minFadeOut, min(seconds, left)) }

    /// The loudness of the old and the new track `elapsed` seconds into the transition (equal power: out² + in² = 1).
    static func gains(elapsed: Double, seconds: Double, outLength: Double) -> (out: Double, in: Double) {
        func part(_ x: Double, _ len: Double) -> Double { len > 0 ? min(1, max(0, x / len)) : 1 }
        let tIn = part(elapsed, seconds), tOut = part(elapsed, outLength)
        return (cos(tOut * .pi / 2), sin(tIn * .pi / 2))
    }
}
