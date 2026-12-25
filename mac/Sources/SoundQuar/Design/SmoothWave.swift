import AppKit
import Combine
import SwiftUI

// Stage 20c: the waveform progress moves smoothly. The site reports the position once a second; instead of
// redrawing the bars then (a visible step), the bars are drawn once into two pictures (grey and accent) and
// the accent one is shown in a layer that clips to its bounds (a plain rectangle clip, no offscreen pass;
// a mask layer cost a GPU pass every frame and dropped frames over the heavier backgrounds) and whose
// width Core Animation slides linearly to the end of the track.
// A report only corrects the slide when it is off by more than ~0.6 s, so there are no tiny jumps back.

/// How a waveform looks: the player bar's dense thin bars, the Home hero's airier bars with a glowing playhead, or the small window's
/// plain line (the player bar shows a line too while the waveform is not there).
enum WaveStyle {
    case player
    case hero
    case line
}

final class SmoothWaveView: NSView {
    var style: WaveStyle = .player
    var bars: [Double] = [] { didSet { if bars != oldValue { barsChanged(oldValue) } } }
    var accent = NSColor.white { didSet { if accent != oldValue { redraw() } } }
    var rest = NSColor.gray { didSet { if rest != oldValue { redraw() } } }
    var round = false { didSet { if round != oldValue { redraw() } } }
    var gothic = false { didSet { if gothic != oldValue { redraw() } } }
    var live = true { didSet { if live != oldValue { apply(force: true) } } }
    /// Seek on mouse up after a drag (player bar) or at once on mouse down (Home hero).
    var dragToSeek = true
    var onSeek: (Double) -> Void = { _ in }

    /// The four layers of the track shown now; while another one comes, the wave uncovers them.
    private let front = CALayer()
    private let restLayer = CALayer()
    private let playedLayer = CALayer()
    private let head = CALayer()          // playhead: always on the hero, on hover/drag in the player bar
    private let headGlow = CALayer()
    private var sub: AnyCancellable?
    private var position = 0.0, duration = 0.0, playing = false
    private var hover = false { didSet { if hover != oldValue { redraw(); apply(force: true) } } }
    private var dragging: Double? { didSet { apply(force: true) } }
    private var placed: CGSize = .zero
    private var tracking: NSTrackingArea?
    // the change of track (0.14.0)
    private var flowSub: AnyCancellable?
    private weak var flow: TrackFlow?
    private(set) var run: FlowRun?
    private var tail: FlowStage?, spot: FlowStage?
    private var waiting: TrackFlow.Wave?
    private var patience: Timer?
    /// How long a plain change waits for the new waveform.
    static let wait = 1.2

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        for l in [front, restLayer, playedLayer, head, headGlow] {
            l.anchorPoint = .zero
            l.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "opacity": NSNull(), "hidden": NSNull(), "mask": NSNull()]
        }
        playedLayer.masksToBounds = true
        playedLayer.contentsGravity = .left        // the picture keeps its size; the layer's width shows part of it
        layer?.addSublayer(front)
        for l in [restLayer, playedLayer, headGlow, head] { front.addSublayer(l) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func bind(_ clock: PlaybackClock) {
        sub = clock.$position.combineLatest(clock.$duration, clock.$playing).sink { [weak self] p, d, pl in
            guard let self else { return }
            let changedPlaying = pl != self.playing || d != self.duration
            self.position = p; self.duration = d; self.playing = pl
            self.apply(force: changedPlaying)
        }
    }

    override func layout() {
        super.layout()
        guard bounds.size != placed else { return }        // not `drawnSize`: a waveform that comes first draws in the new size, but nothing is placed yet
        placed = bounds.size
        endFlow(); redraw(); apply(force: true)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with event: NSEvent) { if style != .hero { hover = true } }
    override func mouseExited(with event: NSEvent) { hover = false }

    // MARK: Drawing the two pictures (only when size, bars or colours change)

    private func redraw() {
        if drawsStill { needsDisplay = true; return }
        guard bounds.width > 1, bounds.height > 1 else { return }
        let scale = window?.backingScaleFactor ?? 2
        let restColor = style == .player && !line ? rest.withAlphaComponent(rest.alphaComponent * (hover ? 1.6 : 1)) : rest
        restLayer.contents = picture(restColor, scale: scale)
        playedLayer.contents = picture(accent, scale: scale)
        for l in [restLayer, playedLayer] { l.contentsScale = scale }
        front.frame = bounds
        restLayer.frame = bounds
        playedLayer.frame = CGRect(x: 0, y: 0, width: playedLayer.bounds.width, height: bounds.height)
        head.backgroundColor = (style == .hero ? accent : line ? .white : NSColor(Palette.ink)).cgColor
        head.cornerRadius = line ? 6 : 0
        head.shadowOpacity = line ? 0.4 : 0; head.shadowRadius = 3; head.shadowOffset = .zero
        headGlow.backgroundColor = accent.withAlphaComponent(0.25).cgColor
    }

    private func picture(_ color: NSColor, scale: CGFloat) -> CGImage? {
        let size = bounds.size
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(color.cgColor)
        for r in barRects(size) {
            let radius: CGFloat
            switch style {
            case _ where line: radius = r.height / 2
            case .player, .line: radius = gothic ? 0 : 1
            case .hero: radius = round ? r.width / 2 : 0
            }
            if radius > 0 { ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.fillPath() }
            else { ctx.fill(r) }
        }
        return ctx.makeImage()
    }

    /// No waveform here: a plain line.
    private var line: Bool { style == .line || style == .player && bars.isEmpty }

    /// The bars, in the same layout the views used before (Canvas in the player bar, draw() on Home).
    private func barRects(_ size: CGSize) -> [CGRect] {
        switch style {
        case _ where line:
            let h: CGFloat = hover || dragging != nil ? 6 : 4
            return [CGRect(x: 0, y: (size.height - h) / 2, width: size.width, height: h)]
        case .player, .line:
            let n = max(1, min(bars.count, Int(size.width / 3)))
            let step = size.width / CGFloat(n)
            return (0..<n).map { i in
                let v = Ambience.level(bars: bars, fraction: Double(i) / Double(max(1, n - 1)))
                let h = max(2, CGFloat(v) * size.height)
                return CGRect(x: CGFloat(i) * step, y: (size.height - h) / 2, width: max(1, step - (gothic ? 1.5 : 1)), height: h)
            }
        case .hero:
            let n = max(1, bars.isEmpty ? 120 : bars.count)
            let step = size.width / CGFloat(n)
            let w = max(1.5, step * 0.55)
            return (0..<n).map { i in
                let v = bars.isEmpty ? 0.08 : bars[i]
                let h = max(3, size.height * CGFloat(v))
                return CGRect(x: CGFloat(i) * step + (step - w) / 2, y: (size.height - h) / 2, width: w, height: h)
            }
        }
    }

    // Preview renders capture views by drawing them, which skips hand-made layers: draw the still frame instead.
    private var drawsStill: Bool { AppMode.stillBackdrop }

    override func draw(_ dirtyRect: NSRect) {
        guard drawsStill, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let f = live && duration > 0 ? min(1, max(0, position / duration)) : 0
        let scale = window?.backingScaleFactor ?? 2
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height); ctx.scaleBy(x: 1, y: -1)     // images are drawn upright
        if let r = picture(rest, scale: scale) { ctx.draw(r, in: bounds) }
        if f > 0, let p = picture(accent, scale: scale) {
            ctx.clip(to: CGRect(x: 0, y: 0, width: bounds.width * CGFloat(f), height: bounds.height))
            ctx.draw(p, in: bounds)
        }
        ctx.restoreGState()
        if style == .hero, f > 0 {
            let x = bounds.width * CGFloat(f)
            accent.withAlphaComponent(0.25).setFill(); NSRect(x: x - 3, y: 0, width: 6, height: bounds.height).fill()
            accent.setFill(); NSRect(x: x - 1, y: 0, width: 2, height: bounds.height).fill()
        }
    }

    // MARK: Another track (0.14.0): the new waveform comes over the old one, whose end plays out on the right

    func bind(_ f: TrackFlow) {
        flow = f
        flowSub = f.events.sink { [weak self] e in self?.take(e) }
    }

    private func take(_ e: TrackFlow.Event) {
        switch e {
        case .began(let w): begin(w)
        case .moved: if let flow, let r = run, r.follows, r.wave.id == flow.wave?.id { r.seat(flow.clock) }
        }
    }

    private func barsChanged(_ old: [Double]) {
        redraw()
        guard !bars.isEmpty else { return }
        if let w = waiting { go(w); return }
        // a waveform that comes after its track: it appears instead of jumping in
        guard old.isEmpty, !drawsStill, FlowMotion.now(self) != .none else { return }
        for l in [restLayer, playedLayer] {
            let t = CATransition(); t.type = .fade; t.duration = 0.25
            l.add(t, forKey: "appear")
        }
    }

    /// Keeps the old waveform in sight as it is. The new track is not in the clock yet.
    private func begin(_ w: TrackFlow.Wave) {
        guard !drawsStill, duration > 0, bounds.width > 1, FlowMotion.now(self) != .none else { endFlow(); return }
        if waiting != nil, !w.mixing { waiting = w; bePatient(); return }        // Next once more: the track between was never seen
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // in the middle of a wave: what is seen now stays, stopped where it is
        var before: (tail: FlowStage, mask: FlowStage)?
        if let run, let tail, let mask = front.mask as? FlowStage {
            let now = CACurrentMediaTime(), stopped = FlowClock(elapsed: run.clock.elapsed(at: now), at: now, rate: 0)
            tail.seat(stopped); mask.seat(stopped)
            tail.sublayers?.filter { $0 is FlowStage }.forEach { $0.removeFromSuperlayer() }      // the one before that is let go
            before = (tail, mask)
            self.tail = nil; front.mask = nil
        }
        endFlow()
        let t = FlowStage(); t.frame = bounds
        let r = CALayer(), p = CALayer(), whole = CALayer()
        r.contents = restLayer.contents; r.contentsScale = restLayer.contentsScale; r.frame = restLayer.frame
        p.contents = playedLayer.contents; p.contentsScale = playedLayer.contentsScale; p.contentsGravity = .left; p.masksToBounds = true
        p.anchorPoint = .zero; p.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(shownFraction), height: bounds.height)
        if let before { t.addSublayer(before.tail) }
        whole.frame = bounds; whole.mask = before?.mask
        whole.addSublayer(r); whole.addSublayer(p); t.addSublayer(whole)
        if w.mixing, w.tail > 0 { FlowStage.move(p, "bounds.size.width", p.bounds.width, bounds.width, over: w.tail) }
        layer?.insertSublayer(t, below: front)
        tail = t
        t.seat(FlowClock())
        front.isHidden = true
        CATransaction.commit()
        if w.mixing { go(w); return }
        waiting = w
        bePatient()
    }

    private func bePatient() {
        patience?.invalidate()
        let timer = Timer(timeInterval: Self.wait, repeats: false) { [weak self] _ in MainActor.assumeIsolated { if let self, let w = self.waiting { self.go(w) } } }
        RunLoop.main.add(timer, forMode: .common); patience = timer
    }

    private func go(_ w: TrackFlow.Wave) {
        waiting = nil; patience?.invalidate(); patience = nil
        let motion = FlowMotion.now(self)
        guard let tail, motion != .none else { endFlow(); return }
        let r = FlowRun.make(w, flow, motion) { [weak self] r in if let self, self.run === r { self.endFlow() } }
        let s = r.wave.seconds, b = bounds
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let cover = FlowStage(); cover.frame = b
        front.mask = cover
        front.isHidden = false
        if motion == .fade {
            let l = CALayer(); l.frame = b; l.backgroundColor = .black
            cover.addSublayer(l)
            FlowStage.move(l, "opacity", 0, 1, over: s)
            for l in tail.sublayers ?? [] { FlowStage.move(l, "opacity", 1, 0, over: s) }
        } else {
            let edge = FlowEdge(SQDesign.look == .cute ? .pixel : .soft, b.size, soft: style == .hero ? 0.07 : 0.05)
            cover.addSublayer(edge.mask(over: s))
            tail.mask = edge.mask(over: s, leaving: true)
            if !SQDesign.plain {                    // a light of the accent colour where the two meet
                let place = FlowStage(); place.frame = b
                let g = CAGradientLayer(), size = b.height * (style == .hero ? 1.9 : 2.8)
                g.type = .radial; g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
                g.colors = [accent.withAlphaComponent(0.3).cgColor, accent.withAlphaComponent(0).cgColor]
                g.bounds = CGRect(x: 0, y: 0, width: size, height: b.height); g.position = CGPoint(x: edge.place(0), y: b.midY)
                FlowStage.move(g, "position.x", edge.place(0), edge.place(1), over: s)
                FlowStage.steps(g, "opacity", FlowStage.swell(sharp: 2), over: s)
                place.addSublayer(g)
                layer?.addSublayer(place)
                spot = place
                r.add(place)
            }
        }
        r.add(tail); r.add(cover)
        CATransaction.commit()
        run = r
    }

    private func endFlow() {
        waiting = nil; patience?.invalidate(); patience = nil
        run?.stop(); run = nil
        guard tail != nil || spot != nil || front.mask != nil || front.isHidden else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tail?.removeFromSuperlayer(); tail = nil
        spot?.removeFromSuperlayer(); spot = nil
        front.mask = nil; front.isHidden = false
        CATransaction.commit()
    }

    /// Checks: where the edge of the wave stands by the layers themselves, 0...1 (nil: no wave).
    var edgeForTests: Double? { run == nil ? nil : (front.mask as? FlowStage).map { min(1, max(0, $0.elapsed / (run?.wave.seconds ?? 1))) } }

    // MARK: Moving the played part

    /// The played fraction shown right now (mid-animation included).
    private var shownFraction: Double {
        guard bounds.width > 0 else { return 0 }
        return Double((playedLayer.presentation() ?? playedLayer).bounds.width / bounds.width)
    }

    private func apply(force: Bool) {
        if drawsStill { needsDisplay = true; return }
        let W = bounds.width
        guard W > 0 else { return }
        let target: Double
        if let d = dragging { target = d }
        else if live, duration > 0 { target = min(1, max(0, position / duration)) }
        else { target = 0 }
        let moving = dragging == nil && live && playing && duration > 0 && target < 1
        // A report close to where the slide already is: leave the running animation alone.
        if !force, moving, playedLayer.animation(forKey: "slide") != nil,
           abs(shownFraction - target) * duration < 0.6 { return }

        playedLayer.removeAnimation(forKey: "slide"); head.removeAnimation(forKey: "slide"); headGlow.removeAnimation(forKey: "slide")
        let h = bounds.height
        playedLayer.frame = CGRect(x: 0, y: 0, width: W * CGFloat(target), height: h)
        let showHead: Bool
        switch style {
        case .hero: showHead = target > 0
        case .player, .line: showHead = live && duration > 0 && (hover || dragging != nil)
        }
        let headW: CGFloat = style == .hero ? 2 : line ? 12 : 1.5
        head.frame = line ? CGRect(x: W * CGFloat(target) - 6, y: (h - 12) / 2, width: 12, height: 12)
                          : CGRect(x: W * CGFloat(target) - headW / 2, y: 0, width: headW, height: h)
        headGlow.frame = CGRect(x: W * CGFloat(target) - 3, y: 0, width: 6, height: h)
        head.opacity = showHead ? 1 : 0
        headGlow.opacity = showHead && style == .hero ? 1 : 0
        guard moving else { return }

        // Slide linearly to the end at the track's own speed (Core Animation runs it, no work for the app).
        let remaining = (1 - target) * duration
        let now = CACurrentMediaTime()
        for (l, key, to) in [(playedLayer, "bounds.size.width", W), (head, "position.x", W - headW / 2), (headGlow, "position.x", W - 3)] {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = key == "bounds.size.width" ? l.bounds.width : l.position.x
            a.toValue = to
            a.duration = remaining
            a.beginTime = l.convertTime(now, from: nil)
            a.timingFunction = CAMediaTimingFunction(name: .linear)
            a.fillMode = .forwards
            a.isRemovedOnCompletion = false
            l.add(a, forKey: "slide")
        }
    }

    // MARK: Seeking

    /// The windows move by their background; this is not background.
    override var mouseDownCanMoveWindow: Bool { false }
    /// The small window takes the first click even when another app is in front.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { style == .line }

    private func fraction(_ e: NSEvent) -> Double {
        let p = convert(e.locationInWindow, from: nil)
        return min(1, max(0, Double(p.x / max(1, bounds.width))))
    }
    override func mouseDown(with event: NSEvent) {
        guard live, duration > 0 || style == .hero else { return }
        if dragToSeek { dragging = fraction(event) } else { onSeek(fraction(event)) }
    }
    override func mouseDragged(with event: NSEvent) { if dragToSeek, dragging != nil { dragging = fraction(event) } }
    override func mouseUp(with event: NSEvent) {
        guard dragToSeek, dragging != nil else { return }
        let f = fraction(event)
        onSeek(f)
        position = f * duration      // keep showing the new place until the page confirms
        dragging = nil
    }
}

/// The player bar's waveform seek bar (stage 20c: replaces the SwiftUI Canvas that redrew every second). Without a waveform: a line.
struct SmoothWaveSeekBar: NSViewRepresentable {
    let clock: PlaybackClock
    let flow: TrackFlow
    let bars: [Double]
    let accent: Color
    var style = WaveStyle.player
    var onSeek: (Double) -> Void

    func makeNSView(context: Context) -> SmoothWaveView {
        let v = SmoothWaveView()
        v.style = style
        v.dragToSeek = true
        v.bind(clock); v.bind(flow)
        return v
    }

    func updateNSView(_ v: SmoothWaveView, context: Context) {
        v.gothic = SQDesign.look == .gothic
        v.bars = bars
        v.accent = NSColor(accent)
        v.rest = NSColor(Palette.ink.opacity(style == .line || bars.isEmpty ? 0.14 : 0.2))
        v.onSeek = onSeek
    }
}
