import AppKit
import Combine
import SwiftUI

/// The change of a cover drawn as a wave: the new picture comes over the old one from left to right, its edge in the character of
/// the theme. Lies over the live cover (`ArtworkView`), is empty while nothing changes, and hands over to it at the end, when both
/// show the same. Everything moves in Core Animation: the page under it is not laid out or drawn again.
struct CoverWave: NSViewRepresentable {
    let flow: TrackFlow
    /// The address of the picture shown now and the picture itself (nil: still on its way).
    let url: URL?
    let picture: CGImage?
    /// "На рёбрах": the same cover as a negative, which develops behind the beam.
    var film: CGImage?
    let radius: CGFloat

    func makeNSView(context: Context) -> CoverWaveView { let v = CoverWaveView(); v.bind(flow); return v }
    func updateNSView(_ v: CoverWaveView, context: Context) { v.radius = radius; v.show(url, picture, film: film) }
}

final class CoverWaveView: NSView {
    var radius: CGFloat = 0 { didSet { if radius != oldValue { needsLayout = true } } }

    private weak var flow: TrackFlow?
    private var sub: AnyCancellable?
    private let clip = CALayer(), base = CALayer()
    private var shown: (url: URL?, picture: CGImage)?
    private var film: CGImage?
    private var waiting: (wave: TrackFlow.Wave, url: URL?, picture: CGImage)?
    private var patience: Timer?
    private(set) var runs: [FlowRun] = []
    private weak var front: CALayer?

    /// How long a change waits for its picture.
    static let wait = 2.5

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clip.masksToBounds = true; clip.cornerCurve = .continuous; clip.isHidden = true
        base.contentsGravity = .resizeAspectFill; base.masksToBounds = true
        for l in [clip, base] { l.actions = Self.quiet }
        clip.addSublayer(base)
        layer?.addSublayer(clip)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    static let quiet: [String: any CAAction] = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "opacity": NSNull(), "hidden": NSNull(), "sublayers": NSNull()]

    func bind(_ f: TrackFlow) {
        flow = f
        sub = f.events.sink { [weak self] e in self?.take(e) }
    }

    override func layout() {
        super.layout()
        guard clip.frame != bounds else { return }
        finish()
        quietly {
            clip.frame = bounds; base.frame = bounds
            clip.cornerRadius = min(radius, min(bounds.width, bounds.height) / 2)
        }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { finish() } }

    private func quietly(_ work: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); work(); CATransaction.commit() }

    // MARK: What happens

    private func take(_ e: TrackFlow.Event) {
        switch e {
        case .began(let w):
            guard bounds.width > 1, let old = shown, FlowMotion.now(self) != .none else { finish(); return }
            // the old cover stays in sight, whatever the view under it does, until the new one is here
            waiting = (w, old.url, old.picture)
            quietly {
                if runs.isEmpty { base.contents = old.picture }
                clip.isHidden = false
            }
            patience?.invalidate()
            let t = Timer(timeInterval: Self.wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.giveUp() } }
            RunLoop.main.add(t, forMode: .common); patience = t
        case .moved:
            guard let flow, let r = runs.last, r.follows, r.wave.id == flow.wave?.id else { return }
            r.seat(flow.clock)
        }
    }

    /// The live cover shows this now.
    func show(_ url: URL?, _ picture: CGImage?, film: CGImage?) {
        guard let picture else { return }
        self.film = film
        let same = shown.map { $0.url == url } ?? false
        shown = (url, picture)
        if same, waiting == nil, let front, front.contents as! CGImage? !== picture { quietly { front.contents = picture } }     // a finer version of the same cover
        guard let w = waiting, w.url != url else { return }
        start(w.wave, from: w.picture, to: picture)
    }

    /// No other picture came: both tracks have the same cover, or it could not be loaded. The live view shows itself.
    private func giveUp() {
        waiting = nil; patience = nil
        guard runs.isEmpty else { return }
        CATransaction.begin(); CATransaction.setAnimationDuration(0.25)
        CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { if let self, self.waiting == nil, self.runs.isEmpty { self.finish() } } }
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 1; a.toValue = 0; a.duration = 0.25
        a.fillMode = .forwards; a.isRemovedOnCompletion = false
        clip.add(a, forKey: "leave")
        CATransaction.commit()
    }

    private func finish() {
        waiting = nil; patience?.invalidate(); patience = nil
        runs.forEach { $0.stop() }; runs = []
        quietly {
            clip.isHidden = true; clip.removeAnimation(forKey: "leave"); base.contents = nil
            clip.sublayers?.filter { $0 !== base }.forEach { $0.removeFromSuperlayer() }
        }
    }

    // MARK: The wave

    private func start(_ w: TrackFlow.Wave, from old: CGImage, to new: CGImage) {
        waiting = nil; patience?.invalidate(); patience = nil
        let motion = FlowMotion.now(self)
        guard motion != .none else { finish(); return }
        let run = FlowRun.make(w, flow, motion) { [weak self] r in
            // under a wave that still waits for its picture the last one stays
            if let self, r === self.runs.last, self.waiting == nil { self.finish() }
        }
        quietly {
            clip.removeAnimation(forKey: "leave")
            let stage = FlowStage(); stage.frame = bounds
            clip.addSublayer(stage)
            if motion == .fade { fade(stage, new, run.wave.seconds) }
            else { draw(stage, runs.isEmpty ? old : nil, new, run.wave.seconds) }
            run.add(stage)
        }
        runs.append(run)
        if runs.count > 3 { runs.removeFirst().stop() }
    }

    private func sheet(_ picture: CGImage?, _ frame: CGRect) -> CALayer {
        let l = CALayer()
        l.contents = picture; l.contentsGravity = .resizeAspectFill; l.masksToBounds = true; l.frame = frame
        return l
    }

    private func fade(_ stage: FlowStage, _ new: CGImage, _ seconds: Double) {
        let l = sheet(new, bounds)
        stage.addSublayer(l); front = l
        FlowStage.move(l, "opacity", 0, 1, over: seconds)
    }

    private func draw(_ stage: FlowStage, _ old: CGImage?, _ new: CGImage, _ seconds: Double) {
        let b = bounds, w = b.width, look = Look.now
        // the old one drifts off and darkens (over an unfinished wave: only darkens)
        if let old {
            let l = sheet(old, b)
            stage.addSublayer(l)
            FlowStage.move(l, "transform.scale", 1, 1.12, over: seconds)
            FlowStage.move(l, "position.x", b.midX, b.midX - w * 0.05, over: seconds)
        }
        let shade = CALayer(); shade.frame = b; shade.backgroundColor = .black
        stage.addSublayer(shade)
        FlowStage.move(shade, "opacity", 0, 0.22, over: seconds)
        // the new one comes to rest behind the edge
        let edge = FlowEdge(look.edge, b.size, soft: look.soft)
        func behind(_ e: FlowEdge, _ picture: CGImage) -> CALayer {
            let box = CALayer(); box.frame = b
            let l = sheet(picture, b)
            FlowStage.move(l, "transform.scale", 1.12, 1, over: seconds, FlowStage.settle)
            FlowStage.move(l, "position.x", b.midX + w * 0.05, b.midX, over: seconds, FlowStage.settle)
            box.addSublayer(l)
            box.mask = e.mask(over: seconds)
            stage.addSublayer(box)
            return l
        }
        if look == .film, let film {
            _ = behind(edge, film)
            // develops into the picture: a wide soft edge half a cover behind the beam, there in time at the end
            let late = FlowEdge(.soft, b.size, soft: 0.3)
            front = behind(late, new)
        } else { front = behind(edge, new) }
        light(stage, look, edge, old ?? new, new, seconds)
    }

    /// What shines or breaks at the edge.
    private func light(_ stage: FlowStage, _ look: Look, _ edge: FlowEdge, _ old: CGImage, _ new: CGImage, _ seconds: Double) {
        let b = bounds, w = b.width, h = b.height, calm = MotionGate.current?.calm ?? false
        func beam(_ width: CGFloat, _ color: NSColor, _ top: CGFloat, tilt: CGFloat) {
            let g = CAGradientLayer()
            g.startPoint = CGPoint(x: 0, y: 0.5); g.endPoint = CGPoint(x: 1, y: 0.5)
            g.colors = [color.withAlphaComponent(0).cgColor, color.withAlphaComponent(top).cgColor, color.withAlphaComponent(0).cgColor]
            g.bounds = CGRect(x: 0, y: 0, width: width, height: h * (tilt == 0 ? 1 : 1.4)); g.position = CGPoint(x: edge.place(0), y: b.midY)
            g.transform = CATransform3DMakeRotation(tilt, 0, 0, 1)
            stage.addSublayer(g)
            FlowStage.move(g, "position.x", edge.place(0), edge.place(1), over: seconds)
            FlowStage.steps(g, "opacity", FlowStage.swell(), over: seconds)
        }
        switch look {
        case .gloss: beam(w * 0.32, .white, 0.75, tilt: 0.22)
        case .film: beam(w * 0.24, NSColor(srgbRed: 0.92, green: 0.98, blue: 1, alpha: 1), 0.9, tilt: 0)
        case .glitch where !calm:
            let n = h > 120 ? 20 : 8, beats = 30
            for i in 0..<n {
                let y = (CGFloat(i) * h / CGFloat(n)).rounded(), H = (CGFloat(i + 1) * h / CGFloat(n)).rounded() - y
                let L = w * (0.1 + 0.16 * abs(sin(CGFloat(i) * 5.1))), k = sin(CGFloat(i) * 12.9), green = k > 0
                let s = CALayer()
                s.contents = green ? new : old; s.contentsGravity = .resize
                s.frame = CGRect(x: 0, y: y, width: L, height: H)
                let shift = k * 0.07, from = (edge.place(0) - L * 0.6) / w, to = (edge.place(1) - L * 0.6) / w
                func rect(_ x: CGFloat) -> CGRect { CGRect(x: x + shift, y: y / h, width: L / w, height: H / h) }
                let a = CABasicAnimation(keyPath: "contentsRect")
                a.fromValue = rect(from); a.toValue = rect(to)
                a.beginTime = FlowStage.zero; a.duration = seconds; a.fillMode = .both; a.isRemovedOnCompletion = false
                s.add(a, forKey: "contentsRect")
                let film = CALayer(), bar = CALayer()
                film.frame = s.bounds
                film.backgroundColor = NSColor(hex: green ? 0x39ff6a : 0xb026ff).withAlphaComponent(green ? 0.3 : 0.4).cgColor
                bar.frame = CGRect(x: L - max(1, w * 0.008), y: 0, width: max(1, w * 0.008), height: H)
                bar.backgroundColor = NSColor(hex: green ? 0x39ff6a : 0xb026ff).cgColor
                s.addSublayer(film); s.addSublayer(bar)
                stage.addSublayer(s)
                FlowStage.move(s, "position.x", from * w + L / 2, to * w + L / 2, over: seconds)
                FlowStage.steps(s, "opacity", (0..<beats).map { abs(sin(Double(i) * 12.9 + Double($0) * 3.7)) > 0.62 ? 0.95 : 0 }, over: seconds, jump: true)
            }
        default: break
        }
    }

    enum Look {
        case soft, smoke, pixel, gloss, glitch, film
        static var now: Look {
            switch SQDesign.look {
            case .classic: return .soft
            case .gothic: return .smoke
            case .cute: return .pixel
            case .y2k: return .gloss
            case .glitch: return .glitch
            case .ribs: return .film
            }
        }
        var edge: FlowEdge.Kind { switch self { case .smoke: return .smoke; case .pixel: return .pixel; case .film: return .film; default: return .soft } }
        var soft: CGFloat { switch self { case .smoke: return 0.34; case .film: return 0.10; default: return 0.24 } }
    }
}
