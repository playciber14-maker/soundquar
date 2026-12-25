import AppKit
import Combine
import QuartzCore

/// A clock of a wave: how many seconds of it have passed, and how fast it goes on (0: it stands).
struct FlowClock: Equatable {
    var elapsed = 0.0, at = 0.0, rate = 0.0
    func elapsed(at t: Double) -> Double { elapsed + (t - at) * rate }
}

/// How one track takes the place of another (0.14.0). The player tells what happens to the sound (`Signal`), the views that show
/// the track (cover, waveform, names) draw it as a wave of the same length: while two tracks are mixed, the wave goes by the clock
/// of the new track, the same that moves the two loudnesses, so a pause or a slow network stops both together.
@MainActor
final class TrackFlow {
    /// What the player says.
    enum Signal: Equatable {
        /// Another track, told before anything on the screen changes: mixed into the old one over `seconds`, which sounds for
        /// `tail` more seconds; or at once (0, 0).
        case began(seconds: Double, tail: Double)
        /// So many seconds into the mixing.
        case at(Double, running: Bool)
        /// The mixing is over, or was cut short by a seek or by another track.
        case ended
    }
    struct Wave: Equatable {
        let id: Int
        let seconds: Double, tail: Double
        /// The two tracks sound together (otherwise only the picture moves).
        let mixing: Bool
    }
    /// moved: the clock was set anew (it stopped, went on, or slipped).
    enum Event: Equatable { case began(Wave), moved }

    /// A change without mixing (Next, a chosen track, a track that just ended).
    static let short = 0.45
    /// What is left of a wave when the mixing is cut short.
    static let hurry = 0.25
    /// The wave may be this far from the sound before it is set right.
    static let slip = 0.12

    /// The app's one, for the background, which no player reaches.
    private(set) static weak var current: TrackFlow?

    let events = PassthroughSubject<Event, Never>()
    private(set) var wave: Wave?
    private(set) var clock = FlowClock()
    private var last = 0.0, standing = 0, over = false
    private let time: () -> Double

    init(time: @escaping () -> Double = CACurrentMediaTime) { self.time = time; Self.current = self }

    /// 0...1 of the wave that goes on; 1 when there is none.
    var progress: Double {
        guard let wave else { return 1 }
        return min(1, max(0, clock.elapsed(at: time()) / wave.seconds))
    }
    /// How long it still takes at full speed.
    var left: Double { wave.map { (1 - progress) * $0.seconds } ?? 0 }

    func take(_ s: Signal) {
        let now = time()
        switch s {
        case .began(let seconds, let tail):
            let mixing = seconds > 0
            let w = Wave(id: (wave?.id ?? 0) + 1, seconds: mixing ? seconds : Self.short, tail: mixing ? tail : 0, mixing: mixing)
            wave = w
            // a mixed one stands until the new track really moves
            clock = FlowClock(elapsed: 0, at: now, rate: mixing ? 0 : 1)
            (last, standing, over) = (0, 0, false)
            events.send(.began(w))
        case .at(let e, let running):
            guard let w = wave, w.mixing, !over else { return }
            standing = e > last + 0.001 ? 0 : standing + 1
            last = e
            let rate = running && standing == 0 ? 1.0 : running && standing < 3 ? clock.rate : 0     // one late report is not a stop
            if rate != clock.rate || abs(clock.elapsed(at: now) - e) > Self.slip {
                clock = FlowClock(elapsed: e, at: now, rate: rate)
                events.send(.moved)
            }
        case .ended:
            guard let w = wave, w.mixing, !over else { return }
            over = true
            let e = min(w.seconds, max(0, clock.elapsed(at: now)))
            clock = FlowClock(elapsed: e, at: now, rate: max(1, (w.seconds - e) / Self.hurry))
            events.send(.moved)
        }
    }
}

/// How much a view may move right now.
enum FlowMotion {
    /// wave: the full picture; fade: the new one simply appears; none: nobody can see it.
    case wave, fade, none

    /// Checks and pictures without a window.
    @MainActor static var forced: FlowMotion?

    @MainActor static func now(_ v: NSView) -> FlowMotion {
        if let forced { return forced }
        guard let w = v.window, w.occlusionState.contains(.visible), !v.isHiddenOrHasHiddenAncestor, !v.visibleRect.isEmpty else { return .none }
        guard let gate = MotionGate.current else { return .wave }
        return gate.level == .off || gate.reduceMotion ? .fade : .wave
    }
}

/// A layer with the wave's time in it: an animation of its sublayers from 0 to `seconds` is the wave from its beginning to its end.
final class FlowStage: CALayer {
    /// Core Animation takes a begin time of 0 for "now".
    static let zero = 1e-9
    static let settle = CAMediaTimingFunction(controlPoints: 0.165, 0.84, 0.44, 1)       // fast, then a long rest

    override init() { super.init() }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }
    override func action(forKey event: String) -> CAAction? { nil }

    func seat(_ c: FlowClock) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        speed = Float(c.rate)
        beginTime = superlayer?.convertTime(c.at, from: nil) ?? c.at
        timeOffset = c.elapsed
        CATransaction.commit()
    }
    /// Where the wave is by this layer's own clock.
    var elapsed: Double { convertTime(CACurrentMediaTime(), from: nil) }

    static func move(_ l: CALayer, _ key: String, _ from: CGFloat, _ to: CGFloat, over seconds: Double, _ timing: CAMediaTimingFunction? = nil) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from; a.toValue = to
        prepare(a, seconds)
        a.timingFunction = timing ?? CAMediaTimingFunction(name: .linear)
        l.add(a, forKey: key)
    }
    static func steps(_ l: CALayer, _ key: String, _ values: [Any], over seconds: Double, jump: Bool = false) {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values
        a.calculationMode = jump ? .discrete : .linear
        prepare(a, seconds)
        l.add(a, forKey: key)
    }
    private static func prepare(_ a: CAAnimation, _ seconds: Double) {
        a.beginTime = zero; a.duration = max(0.001, seconds)
        a.fillMode = .both; a.isRemovedOnCompletion = false
    }
    /// Comes up, stays, goes down again.
    static func swell(_ top: Double = 1, sharp: Double = 1) -> [Any] { (0...12).map { top * min(1, sin(.pi * Double($0) / 12) * sharp) } }
}

/// One wave in one view: its stages, their clock, and the end.
@MainActor
final class FlowRun {
    let wave: TrackFlow.Wave
    /// Goes by the player's clock; otherwise by its own (a change without mixing starts when its picture is there).
    let follows: Bool
    private(set) var clock: FlowClock
    private var stages: [FlowStage] = []
    private var timer: Timer?
    private let done: @MainActor (FlowRun) -> Void

    init(_ wave: TrackFlow.Wave, clock: FlowClock, follows: Bool, done: @escaping @MainActor (FlowRun) -> Void) {
        (self.wave, self.clock, self.follows, self.done) = (wave, clock, follows, done)
    }

    /// The wave as a view should show it now: along with the sound, or, when that is (nearly) over, a short one of its own.
    static func make(_ w: TrackFlow.Wave, _ flow: TrackFlow?, _ motion: FlowMotion, done: @escaping @MainActor (FlowRun) -> Void) -> FlowRun {
        if w.mixing, let flow, flow.wave?.id == w.id, flow.progress < 0.9 { return FlowRun(w, clock: flow.clock, follows: true, done: done) }
        let own = TrackFlow.Wave(id: w.id, seconds: motion == .fade ? TrackFlow.hurry : TrackFlow.short, tail: 0, mixing: false)
        return FlowRun(own, clock: FlowClock(elapsed: 0, at: CACurrentMediaTime(), rate: 1), follows: false, done: done)
    }

    /// `stage` is in its place among the layers already.
    func add(_ stage: FlowStage) { stage.seat(clock); stages.append(stage); if stages.count == 1 { plan() } }
    func seat(_ c: FlowClock) { clock = c; stages.forEach { $0.seat(c) }; plan() }
    func stop() { timer?.invalidate(); timer = nil }

    private func plan() {
        stop()
        guard clock.rate > 0 else { return }
        let rest = max(0, (wave.seconds - clock.elapsed(at: CACurrentMediaTime())) / clock.rate)
        let t = Timer(timeInterval: rest + 0.03, repeats: false) { [weak self] _ in MainActor.assumeIsolated { if let self { self.timer = nil; self.done(self) } } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
}

/// The edge of the wave, in the character of the theme.
struct FlowEdge {
    enum Kind: String { case soft, smoke, pixel, film }
    let kind: Kind
    /// Half the width of the soft part and the air on both sides, in points: the edge starts and ends out of sight.
    let half: CGFloat, pad: CGFloat
    let size: CGSize

    init(_ kind: Kind, _ size: CGSize, soft: CGFloat) {
        self.kind = kind; self.size = size
        half = max(1, (size.width * soft).rounded())
        pad = (half * (kind == .smoke ? 1.85 : 1.45)).rounded()
    }

    /// Where the middle of the edge is.
    func place(_ p: Double) -> CGFloat { -pad + (size.width + pad * 2) * CGFloat(p) }

    /// A layer that uncovers what is under it from left to right (`leaving`: covers it) as the wave goes; to be used as a mask.
    /// `late`, `length`: it starts and takes so many seconds.
    @MainActor func mask(over seconds: Double, leaving: Bool = false) -> CALayer {
        let l = CALayer()
        l.contents = picture(leaving: leaving)
        l.magnificationFilter = kind == .pixel ? .nearest : .linear
        l.anchorPoint = .zero
        l.bounds = CGRect(x: 0, y: 0, width: size.width + pad * 2, height: size.height)
        let from = leaving ? -pad * 2 : -(size.width + pad * 2)
        l.position = CGPoint(x: from, y: 0)
        FlowStage.move(l, "position.x", from, from + size.width + pad * 2, over: seconds)
        return l
    }

    @MainActor private static var made: [String: CGImage] = [:]

    /// Opaque up to the edge, clear after it (`leaving`: the other way round). One pixel a point: it is soft anyway.
    @MainActor func picture(leaving: Bool) -> CGImage? {
        let w = Int(size.width + pad * 2), h = max(1, Int(size.height.rounded()))
        let key = "\(kind.rawValue) \(w) \(h) \(half) \(leaving)"
        if let c = Self.made[key] { return c }
        guard w > 1, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let raw = ctx.data else { return nil }
        let out = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let edge = leaving ? pad : size.width + pad, cell = CGFloat(h) / max(6, (CGFloat(h) / (h > 120 ? 12 : 6)).rounded())
        for y in 0..<h {
            let f = CGFloat(y) / CGFloat(h)
            let wander = (sin(f * 5) * 0.5 + sin(f * 11 + 1) * 0.22) * half * (kind == .smoke ? 1.1 : kind == .soft ? 0.55 : 0)
            let e = edge + wander
            let j = Int(CGFloat(y) / cell)
            for x in 0..<w {
                var a: CGFloat
                if kind == .pixel {
                    let i = Int(CGFloat(x) / cell)
                    a = (edge - (CGFloat(i) + 0.5) * cell) / half + CGFloat((i * 7 + j * 13) % 9) / 9 - 0.5 > 0 ? 1 : 0
                } else {
                    let t = (CGFloat(x) - (e - half)) / (half * 2)
                    a = t <= 0 ? 1 : t >= 1 ? 0 : t < 0.5 ? 1 - 0.9 * t : 0.55 * (1 - (t - 0.5) * 2)
                }
                if leaving { a = 1 - a }
                out[(y * w + x) * 4 + 3] = UInt8(a * 255)
            }
        }
        let made = ctx.makeImage()
        if Self.made.count > 24 { Self.made = [:] }
        Self.made[key] = made
        return made
    }
}
