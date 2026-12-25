import AppKit
import Combine
import SwiftUI

/// Words that belong to the playing track (its title and artist): when the track changes, the old ones slide up and out and the new
/// ones come in from below. The old ones are a picture taken at that moment, so SwiftUI lays the new ones out once and the movement
/// is Core Animation's. Its own layout root: environment objects do not reach inside.
struct FlowSwap<Content: View>: NSViewRepresentable {
    let flow: TrackFlow
    /// Which track these words belong to.
    let key: String
    let content: Content

    init(_ flow: TrackFlow, key: String, @ViewBuilder _ content: () -> Content) { self.flow = flow; self.key = key; self.content = content() }

    func makeNSView(context: Context) -> FlowSwapView { let v = FlowSwapView(NSHostingController(rootView: AnyView(content)), key: key); v.bind(flow); return v }
    func updateNSView(_ v: FlowSwapView, context: Context) { v.show(AnyView(content), key: key) }
    func sizeThatFits(_ p: ProposedViewSize, nsView: FlowSwapView, context: Context) -> CGSize? {
        let far: CGFloat = 10_000
        return nsView.host.sizeThatFits(in: CGSize(width: min(far, p.width ?? far), height: min(far, p.height ?? far)))
    }
}

final class FlowSwapView: NSView {
    let host: NSHostingController<AnyView>
    private var key: String
    private var sub: AnyCancellable?
    private var ghost: (picture: CGImage, size: CGSize, short: Bool, at: Double)?
    private(set) var leaving: CALayer?

    /// A long mixing leaves time to read; a plain change is over as fast as its cover.
    static func seconds(short: Bool) -> Double { short ? 0.35 : 0.7 }

    init(_ host: NSHostingController<AnyView>, key: String) {
        self.host = host; self.key = key
        super.init(frame: .zero)
        host.sizingOptions = []
        wantsLayer = true
        host.view.autoresizingMask = [.width, .height]
        addSubview(host.view)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    /// Only words: a click goes to what is around them (moving the window, a double click).
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); host.view.frame = bounds }

    func bind(_ f: TrackFlow) {
        sub = f.events.sink { [weak self] e in if case .began(let w) = e { self?.remember(short: !w.mixing) } }
    }

    /// A picture of the words as they are, before the new track comes.
    private func remember(short: Bool) {
        ghost = nil
        guard bounds.width > 1, bounds.height > 1, FlowMotion.now(self) != .none, let rep = host.view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        host.view.cacheDisplay(in: bounds, to: rep)
        if let i = rep.cgImage { ghost = (i, bounds.size, short, CACurrentMediaTime()) }
    }

    func show(_ content: AnyView, key: String) {
        host.rootView = content
        guard key != self.key else { return }
        self.key = key
        guard let g = ghost, CACurrentMediaTime() - g.at < CoverWaveView.wait else { ghost = nil; return }
        ghost = nil
        swap(g.picture, g.size, FlowSwapView.seconds(short: g.short), still: FlowMotion.now(self) == .fade)
    }

    private func swap(_ old: CGImage, _ size: CGSize, _ seconds: Double, still: Bool) {
        guard let root = layer, let new = host.view.layer else { return }
        leaving?.removeFromSuperlayer()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let l = CALayer()
        l.contents = old; l.contentsScale = CGFloat(old.width) / size.width; l.contentsGravity = .topLeft
        l.frame = CGRect(origin: .zero, size: size)
        l.opacity = 0
        root.addSublayer(l); leaving = l
        CATransaction.setCompletionBlock { [weak self, weak l] in
            MainActor.assumeIsolated {
                l?.removeFromSuperlayer()
                if let self, self.leaving == nil || self.leaving === l { self.leaving = nil }
            }
        }
        func run(_ l: CALayer, _ key: String, _ values: [CGFloat], _ times: [NSNumber]) {
            let a = CAKeyframeAnimation(keyPath: key)
            a.values = values; a.keyTimes = times; a.duration = seconds
            a.timingFunctions = values.dropFirst().map { _ in FlowStage.settle }
            l.add(a, forKey: "swap " + key)
        }
        // the old words are nearly gone when the new ones come, so that they are never read on top of each other
        run(l, "opacity", [1, 0, 0], [0, 0.45, 1])
        run(new, "opacity", [0, 0, 1], [0, 0.15, 1])
        if !still {
            let step = min(14, size.height * 0.35)
            run(l, "transform.translation.y", [0, -step], [0, 1])
            run(new, "transform.translation.y", [step, step, 0], [0, 0.15, 1])
        }
        CATransaction.commit()
    }
}
