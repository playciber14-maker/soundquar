import AppKit
import Combine
import SwiftUI

// What moves on the pages of "На рёбрах". Everything endless is done by Core Animation: the page itself is not drawn again,
// a page that is put away or an app window that cannot be seen moves nothing.

/// A view whose layers move while `running` and while it can be seen.
class MovingView: NSView {
    var running = false { didSet { if running != oldValue { refresh() } } }
    private(set) var moving = false
    init() { super.init(frame: .zero); wantsLayer = true; layerContentsRedrawPolicy = .never }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); moving = false; refresh() }
    override func viewDidHide() { super.viewDidHide(); refresh() }
    override func viewDidUnhide() { super.viewDidUnhide(); refresh() }
    final func refresh() {
        let now = running && window != nil && !isHiddenOrHasHiddenAncestor
        guard now != moving else { return }
        moving = now
        now ? start() : stop()
    }
    func start() {}
    func stop() {}

    static func still(_ body: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit() }
}

/// Tells when its page is opened (pages are kept and only hidden, `onAppear` comes once).
struct PageOpened: NSViewRepresentable {
    let action: () -> Void
    func makeNSView(context: Context) -> Eye { let v = Eye(); v.action = action; return v }
    func updateNSView(_ v: Eye, context: Context) { v.action = action }
    final class Eye: NSView {
        var action: () -> Void = {}
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); tell() }
        override func viewDidUnhide() { super.viewDidUnhide(); tell() }
        private func tell() {
            guard window != nil, !isHiddenOrHasHiddenAncestor else { return }
            DispatchQueue.main.async { [weak self] in self?.action() }
        }
    }
}

// MARK: Garland

/// The light of one bulb: it goes down and up again, every bulb in its own time.
struct BulbLight: NSViewRepresentable {
    let index: Int
    let running: Bool
    func makeNSView(context: Context) -> Light { Light() }
    func updateNSView(_ v: Light, context: Context) { v.set(index); v.running = running }

    final class Light: MovingView {
        private var index: Int?
        func set(_ i: Int) {
            guard i != index else { return }
            index = i
            Self.still { layer?.contents = Bulb.picture(i, glow: true); layer?.contentsGravity = .resizeAspect }
            if moving { start() }
        }
        /// How bright bulb `i` is along its own turn, and how long the turn is.
        nonisolated static func plan(_ i: Int) -> (values: [Double], seconds: Double, from: Double) {
            var r = SeededRandom(seed: UInt64(bitPattern: Int64(i)) &* 0x9e37_79b9 | 1)
            func rnd() -> Double { Double(r.next() % 1000) / 1000 }
            let low = 0.12 + 0.2 * rnd(), s = 2.4 + 2.4 * rnd()
            return ([1, 0.92, low, 0.8, 1, 0.55 + 0.3 * rnd(), 1], s, s * rnd())
        }
        override func start() {
            let p = Self.plan(index ?? 0), a = CAKeyframeAnimation(keyPath: "opacity")
            a.values = p.values; a.keyTimes = [0, 0.3, 0.4, 0.5, 0.72, 0.8, 1]
            a.duration = p.seconds; a.timeOffset = p.from; a.repeatCount = .infinity; a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 20, preferred: 15)
            layer?.add(a, forKey: "twinkle")
        }
        override func stop() { layer?.removeAnimation(forKey: "twinkle") }
    }
}

// MARK: The arm of the Catalog's skeleton

/// The raised arm with its sparkler: waves when `waves` grows, the sparkler burns while `running`.
struct ArmLayers: NSViewRepresentable {
    let arm: CGImage
    let wire: CGImage?
    let sparks: [CGImage]
    let k: CGFloat
    let waves: Int
    let running: Bool
    func makeNSView(context: Context) -> Arm { Arm() }
    func updateNSView(_ v: Arm, context: Context) {
        v.set(arm, wire, sparks, k); v.running = running
        if v.waves != waves { v.waves = waves; if waves > 0 { v.wave() } }
    }

    final class Arm: MovingView {
        var waves = 0
        private let limb = CALayer(), bone = CALayer(), wire = CALayer(), fire = CALayer()
        private var frames: [CGImage] = []
        override init() {
            super.init()
            for l in [bone, wire, fire] { l.contentsGravity = .resize; limb.addSublayer(l) }
            layer?.addSublayer(limb)
        }
        required init?(coder: NSCoder) { fatalError() }

        func set(_ a: CGImage, _ w: CGImage?, _ s: [CGImage], _ k: CGFloat) {
            let W = Skeleton.film.width * k, H = Skeleton.film.height * k, e = Skeleton.elbow, p = Skeleton.sparkler
            func up(_ r: CGRect) -> CGRect { CGRect(x: r.minX * k, y: H - r.maxY * k, width: r.width * k, height: r.height * k) }
            Self.still {
                limb.bounds = CGRect(x: 0, y: 0, width: W, height: H)
                limb.anchorPoint = CGPoint(x: e.x / Skeleton.film.width, y: 1 - e.y / Skeleton.film.height)
                limb.position = CGPoint(x: e.x * k, y: H - e.y * k)
                bone.contents = a; bone.frame = up(RibsFilm.place("skeleton-arm"))
                wire.contents = w; wire.frame = up(RibsFilm.place("skeleton-spark")); wire.isHidden = w == nil
                fire.contents = s.first; fire.frame = up(CGRect(x: p.x - 40, y: p.y - 40, width: 80, height: 80)); fire.isHidden = w == nil
            }
            let burns = !frames.isEmpty
            frames = w == nil ? [] : s
            if moving, burns != !frames.isEmpty { burns ? stop() : start() }
        }
        func wave() {
            guard moving else { return }
            let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            a.values = [0, 0.15, -0.1, 0.15, -0.1, 0.13, 0]
            a.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 0.45, 0, 0.55, 1), count: 6)
            a.duration = 2.6; a.beginTime = CACurrentMediaTime() + 0.35
            limb.add(a, forKey: "wave")
        }
        override func start() {
            guard frames.count > 1 else { return }
            let a = CAKeyframeAnimation(keyPath: "contents")
            a.values = frames; a.calculationMode = .discrete; a.duration = Double(frames.count) / 10
            a.repeatCount = .infinity; a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
            fire.add(a, forKey: "burn")
        }
        override func stop() { fire.removeAllAnimations(); limb.removeAllAnimations() }
    }
}

// MARK: The playlist's record

/// The playing playlist's record turns: with the music, and stands where it stopped on a pause.
struct TurningRecord: NSViewRepresentable {
    let image: CGImage
    let clock: PlaybackClock
    let running: Bool
    static let seconds = 12.0
    func makeNSView(context: Context) -> Record { let v = Record(); v.bind(clock); return v }
    func updateNSView(_ v: Record, context: Context) { v.set(image); v.running = running }

    final class Record: MovingView {
        private let disc = CALayer()
        private var sub: AnyCancellable?
        private var playing = false
        override init() { super.init(); disc.contentsGravity = .resizeAspect; layer?.addSublayer(disc) }
        required init?(coder: NSCoder) { fatalError() }
        func bind(_ c: PlaybackClock) { sub = c.$playing.removeDuplicates().sink { [weak self] p in self?.playing = p; self?.turn() } }
        func set(_ i: CGImage) { Self.still { disc.contents = i } }
        override func layout() {
            super.layout()
            Self.still { disc.bounds = bounds; disc.position = CGPoint(x: bounds.midX, y: bounds.midY) }
        }
        override func start() { turn() }
        override func stop() { turn() }
        private(set) var angle = 0.0
        /// Turns on from where the record stands, or stops it there.
        private func turn() {
            let on = moving && playing, turning = disc.animation(forKey: "turn") != nil
            guard on != turning else { return }
            if on {
                let a = CABasicAnimation(keyPath: "transform.rotation.z")
                a.fromValue = angle; a.toValue = angle - 2 * .pi; a.duration = TurningRecord.seconds
                a.repeatCount = .infinity; a.isRemovedOnCompletion = false
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
                disc.add(a, forKey: "turn")
            } else {
                if let now = disc.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double { angle = now }
                disc.removeAnimation(forKey: "turn")
                Self.still { disc.transform = CATransform3DMakeRotation(angle, 0, 0, 1) }
            }
        }
    }
}

/// The record in the envelope: a still picture until its playlist plays, then it turns.
struct PlaylistRecord: View {
    let url: URL?
    let seed: Int
    let size: CGFloat
    let lit: Bool
    let clock: PlaybackClock
    @EnvironmentObject private var motion: MotionGate
    @State private var colour: CGImage?

    var body: some View {
        let turns = lit && !AppMode.stillBackdrop && !motion.calm && motion.level != .off && !motion.reduceMotion
        ZStack {
            if turns, let colour { TurningRecord(image: colour, clock: clock, running: motion.running).transition(.asymmetric(insertion: .identity, removal: .opacity)) } else {
                FilmDisc(url: url, seed: seed, size: size, lit: lit)
            }
        }
        .frame(width: size, height: size)
        .task(id: turns ? url : nil) {
            guard turns else { colour = nil; return }
            let k = FilmRecord.Kind.of(size), s = UInt64(abs(seed))
            if let url { colour = await ImageCache.shared.load(url, k.variant(lit: true)) }
            if colour == nil { colour = await Task.detached(priority: .userInitiated) { FilmRecord.bare(k, seed: s) }.value }
        }
    }
}
