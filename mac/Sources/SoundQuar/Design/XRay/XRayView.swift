import AppKit
import Combine
import QuartzCore
import SwiftUI

/// A piece of the light table: draws its model with Metal while something moves and sleeps otherwise.
/// Captions, clips and the red mark are ordinary layers that follow the same model.
final class XRayView: NSView {
    enum Kind { case table, strip, record }
    struct Next: Equatable { let key: String, title: String, detail: String }

    /// The window is being photographed for the blur under the player card: draw the picture as well.
    static var snapshot = false
    /// Benches: draw in a window that is off the screen too (60 times a second by a timer, a display link sleeps there).
    static var unseen = false
    private var timer: Timer?
    private var rate: Float = 60

    let kind: Kind
    let model: XRayModel
    var onSeek: (Double) -> Void = { _ in }
    var onFilm: (String) -> Void = { _ in }
    /// The clock belongs to the track shown here (Home may show a track that is not playing).
    var live = true { didSet { if live != oldValue { takeClock(force: true) } } }
    var staticDuration = 0.0 { didSet { if staticDuration != oldValue { takeClock(force: false) } } }
    var ground = RibsColor.lamp { didSet { if ground != oldValue { wake() } } }
    var trackKey = "" { didSet { if trackKey != oldValue { if !oldValue.isEmpty { model.newTrack() }; holdUntil = 0; wake() } } }
    var bars: [Double] = [] { didSet { if bars != oldValue { model.setBars(bars); if model.sweep == nil { renderer?.cut(bars) }; wake() } } }
    private(set) var next: [Next] = []

    private let metal = CAMetalLayer()
    private var renderer: XRayRenderer?
    private var link: CADisplayLink?
    private var last = 0.0, awakeUntil = 0.0
    private var subs: Set<AnyCancellable> = []
    private var clock: (p: Double, d: Double, playing: Bool) = (0, 0, false)
    private var dragging = false, holdUntil = 0.0
    private var hint: Double?
    private var tracking: NSTrackingArea?
    private var marks: [String: CALayer] = [:]
    private var pictures: [String: (CGImage, CGSize)] = [:]
    private(set) var framesDrawn = 0, frameTime = 0.0        // how many, and the main thread's seconds in them (bench)

    init(kind: Kind) {
        self.kind = kind
        model = XRayModel(record: kind != .strip, spine: kind != .record)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = kind == .table
        metal.pixelFormat = XRayEngine.pixelFormat; metal.framebufferOnly = true; metal.isOpaque = true
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.contentsGravity = .topLeft; metal.isHidden = true; metal.anchorPoint = .zero
        metal.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(metal)
        XRayEngine.prepare()
        NotificationCenter.default.publisher(for: XRayEngine.ready).receive(on: RunLoop.main).sink { [weak self] _ in self?.engineReady() }.store(in: &subs)
        if let gate = MotionGate.current {
            gate.$level.combineLatest(gate.$reduceMotion).sink { [weak self] level, reduce in
                self?.model.motion = level == .off || reduce ? .still : level == .calm ? .calm : .full
                self?.wake()
            }.store(in: &subs)
        }
        engineReady()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var wantsDefaultClipping: Bool { kind == .table }

    private func engineReady() {
        guard renderer == nil, let e = XRayEngine.shared else { return }
        renderer = XRayRenderer(e); renderer?.cut(bars)
        metal.device = e.device
        needsLayout = true
        if AppMode.stillBackdrop { needsDisplay = true } else { wake() }
    }

    // MARK: What is shown

    func bind(_ c: PlaybackClock) {
        c.$position.combineLatest(c.$duration, c.$playing).sink { [weak self] p, d, pl in
            guard let self else { return }
            self.clock = (p, d, pl); self.takeClock(force: false)
        }.store(in: &subs)
    }

    // Another track (0.14.0): a beam goes over the picture as long as the two tracks are mixed; the bones change behind it.
    private weak var flow: TrackFlow?
    private var run: FlowRun?

    func bind(_ f: TrackFlow) {
        flow = f
        f.events.sink { [weak self] e in self?.take(e) }.store(in: &subs)
    }

    private func take(_ e: TrackFlow.Event) {
        switch e {
        case .began(let w):
            endSweep()
            guard live, let flow, model.duration > 0, model.motion != .still, Self.unseen || canBeSeen, let layer else { return }
            model.beginSweep()
            let r = spineRect(), stage = FlowStage(), g = CAGradientLayer(), s = w.seconds
            let ray = NSColor(srgbRed: 0.92, green: 0.98, blue: 1, alpha: 1), run = FlowRun(w, clock: flow.clock, follows: true) { [weak self] _ in self?.endSweep() }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            stage.frame = bounds; stage.masksToBounds = true
            g.startPoint = CGPoint(x: 0, y: 0.5); g.endPoint = CGPoint(x: 1, y: 0.5)
            g.colors = [0, 0.9, 0].map { ray.withAlphaComponent($0).cgColor }
            g.bounds = CGRect(x: 0, y: 0, width: kind == .table ? 110 * plan.u : kind == .strip ? bounds.height * 2.2 : bounds.width * 0.24, height: bounds.height)
            g.position = CGPoint(x: r.minX, y: bounds.midY)
            FlowStage.move(g, "position.x", r.minX, r.maxX, over: s)
            FlowStage.steps(g, "opacity", FlowStage.swell(sharp: 3), over: s)
            stage.addSublayer(g); layer.insertSublayer(stage, above: metal)
            run.add(stage); beam = stage
            CATransaction.commit()
            self.run = run
            wake()
        case .moved:
            guard let run, let flow, run.wave.id == flow.wave?.id else { return }
            run.seat(flow.clock); wake()
        }
    }
    private var beam: FlowStage?

    private func stepSweep() {
        guard let s = model.sweep, let flow else { return }
        let p = flow.progress
        model.sweep(to: p, passed: p * (flow.wave?.seconds ?? 0))
        renderer?.cut(bars, over: s.bars, p)
    }
    private func endSweep() {
        run?.stop(); run = nil
        beam?.removeFromSuperlayer(); beam = nil
        guard model.sweep != nil else { return }
        model.sweep(to: 1, passed: 0)
        renderer?.cut(bars); wake()
    }

    private func takeClock(force: Bool) {
        let d = live && clock.d > 0 ? clock.d : staticDuration
        model.setDuration(d); model.setPlaying(live && clock.playing)
        if !dragging, force || CACurrentMediaTime() > holdUntil || abs(clock.p - model.t) < 2 { model.report(position: live ? clock.p : 0) }
        wake()
    }

    func setNext(_ n: [Next]) {
        guard n != next else { return }
        next = n
        model.setFilms(n.map(\.key)); refreshAccessibility(); wake()
    }

    /// How tall the title and the artist are over this table (SwiftUI draws them): the spine makes room for them.
    var words: CGFloat = 0 { didSet { if words != oldValue { wake() } } }
    private var plan: RibsLayout { RibsLayout(width: max(1, bounds.width), tally: model.newYear, words: words) }

    private var stage: XRayStage {
        var s = XRayStage(size: bounds.size)
        s.ground = ground
        switch kind {
        case .table:
            let l = plan
            s.unit = l.u; s.origin = CGPoint(x: l.ox, y: 0); s.record = (52, 30, 1); s.films = true
            s.spine = (CGRect(x: 24, y: l.spineY / l.u, width: 1232, height: 88), 0.17, 7, 5)
        case .strip:
            s.spine = (CGRect(origin: .zero, size: bounds.size), 0.21, 4, 1)
        case .record:
            let d = min(bounds.width, bounds.height)
            s.record = (Double(bounds.width - d) / 2, Double(bounds.height - d) / 2, Double(d) / 480)
        }
        return s
    }

    // MARK: The loop

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    private var canBeSeen: Bool {
        guard let w = window, !isHiddenOrHasHiddenAncestor, bounds.width > 1, bounds.height > 1 else { return false }
        return (w.occlusionState.contains(.visible) || Self.unseen && w.isVisible) && !visibleRect.isEmpty
    }

    /// Something changed: draw for at least a few seconds more.
    func wake() {
        if AppMode.stillBackdrop { needsDisplay = true; return }
        awakeUntil = CACurrentMediaTime() + 4.2
        guard renderer != nil, canBeSeen else { return }
        if model.motion == .still { sleep(); model.settle(1.5); drawFrame(); return }
        if Self.unseen {
            if timer == nil { timer = .scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.frame(at: CACurrentMediaTime()) } } }
            return
        }
        if link == nil {
            link = displayLink(target: self, selector: #selector(tick(_:)))
            rate = 60; link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = false
    }

    private func sleep() { link?.isPaused = true; timer?.invalidate(); timer = nil; last = 0 }
    @objc private func tick(_ l: CADisplayLink) { frame(at: l.targetTimestamp) }
    private func frame(at t: Double) {
        guard canBeSeen else { sleep(); return }
        if timer != nil, last > 0, t - last < 1 / Double(rate) - 0.005 { return }
        stepSweep()
        model.step(last > 0 ? min(0.05, max(0.001, t - last)) : 1.0 / 60)
        last = t
        drawFrame()
        let wanted: Float = model.quick || dragging ? 60 : kind == .table ? 30 : 20
        if wanted != rate {
            rate = wanted
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, wanted), maximum: wanted, preferred: wanted)
        }
        if CACurrentMediaTime() > awakeUntil, !model.playing || !live { sleep() }
    }
    var asleep: Bool { timer == nil && link?.isPaused ?? true }

    private func drawFrame() {
        guard let renderer, bounds.width > 1 else { return }
        let began = CACurrentMediaTime(); defer { frameTime += CACurrentMediaTime() - began }
        let px = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if metal.drawableSize != px { metal.drawableSize = px }
        guard let d = metal.nextDrawable(), let cmd = renderer.engine.queue.makeCommandBuffer() else { return }
        renderer.encode(model, stage, scale: scale, into: d.texture, cmd)
        cmd.present(d); cmd.commit()
        framesDrawn += 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        metal.isHidden = false
        placeMarks()
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sleep(); link?.invalidate(); link = nil
        NotificationCenter.default.removeObserver(self)
        guard let w = window else { return }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(seen), name: NSWindow.didChangeOcclusionStateNotification, object: w)
        if let clip = enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            nc.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        }
        wake()
    }
    @objc private func seen() { wake() }
    @objc private func scrolled() { if asleep, model.playing { wake() } }
    override func viewDidUnhide() { super.viewDidUnhide(); wake() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); pictures = [:]; needsLayout = true }
    override func layout() {
        super.layout()
        metal.contentsScale = scale; metal.frame = bounds
        if kind == .strip, bounds.height > 4 { model.fixedVertebrae = min(120, max(12, Int(bounds.width / (bounds.height * 0.44)))) }
        if !AppMode.stillBackdrop, renderer != nil, canBeSeen, !metal.isHidden { drawFrame() }
        wake()
    }

    // Pictures of the window draw views, not layers: the same frame, made as a picture.
    override func draw(_ dirtyRect: NSRect) {
        guard AppMode.stillBackdrop || Self.snapshot, let renderer, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let scale = Self.snapshot ? 0.5 : self.scale
        if Self.snapshot {} else if model.now < 1 { model.settle(5) } else { model.settle(0.5) }
        func put(_ i: CGImage, _ r: CGRect) {
            ctx.saveGState(); ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(i, in: CGRect(origin: .zero, size: r.size)); ctx.restoreGState()
        }
        if let i = renderer.picture(model, stage, scale: scale) { put(i, bounds) }
        for m in marksNow() { ctx.setAlpha(m.opacity); put(m.image, CGRect(origin: m.at, size: m.size)); ctx.setAlpha(1) }
    }

    // MARK: Captions, clips, the red mark

    private struct Mark { let id: String, image: CGImage, at: CGPoint, size: CGSize, opacity: CGFloat }

    private func placeMarks() {
        let list = marksNow()
        let ids = Set(list.map(\.id))
        for (k, l) in marks where !ids.contains(k) { l.removeFromSuperlayer(); marks[k] = nil }
        for m in list {
            let l = marks[m.id] ?? { let l = CALayer(); l.anchorPoint = .zero; layer?.addSublayer(l); marks[m.id] = l; return l }()
            if l.contents as! CGImage? !== m.image { l.contents = m.image; l.contentsScale = scale }
            let f = CGRect(origin: m.at, size: m.size)
            if l.frame != f { l.frame = f }
            if l.opacity != Float(m.opacity) { l.opacity = Float(m.opacity) }
        }
    }

    private func marksNow() -> [Mark] {
        var o: [Mark] = []
        if kind == .record {                           // the star on the top of the fir tree
            let d = min(bounds.width, bounds.height), k = d / 480
            if model.newYear, let s = picture("star\(Int(d))", { Self.star(max(6.5, 25 * k)) }) {
                o.append(Mark(id: "star", image: s.0, at: CGPoint(x: bounds.midX - s.1.width / 2, y: bounds.midY - d / 2 + 36 * k - s.1.height / 2), size: s.1, opacity: 1))
            }
            return o
        }
        if kind == .strip {
            if model.duration > 0, let i = picture("mark", { Self.stroke(width: 2.6, height: self.bounds.height + 6) }) {
                o.append(Mark(id: "mark", image: i.0, at: CGPoint(x: bounds.width * model.fraction - i.1.width / 2, y: -3), size: i.1, opacity: markIn))
                if let s = model.sweep, markIn < 1 {
                    o.append(Mark(id: "old mark", image: i.0, at: CGPoint(x: bounds.width * s.fraction - i.1.width / 2, y: -3), size: i.1, opacity: 1 - markIn))
                }
            }
            return o
        }
        let l = plan, u = l.u
        func X(_ x: Double) -> CGFloat { l.ox + CGFloat(x) * u }
        if model.newYear, let s = picture("star\(Int(u * 100))", { Self.star(25 * u) }) {
            o.append(Mark(id: "star", image: s.0, at: CGPoint(x: X(292) - s.1.width / 2, y: 66 * u - s.1.height / 2), size: s.1, opacity: 1))
        }
        for (n, f) in model.films.enumerated() {
            let id = f.key + "·\(f.scene.rawValue)", z = f.scene.size
            if let c = picture("clip", { Self.clip(u) }) {
                o.append(Mark(id: "clip" + id, image: c.0, at: CGPoint(x: X(f.x) + (z.width * u - c.1.width) / 2, y: -1 + min(0, f.y * 0.12) * u), size: c.1, opacity: f.op))
            }
            guard let t = next.first(where: { $0.key == f.key }) ?? gone[f.key] else { continue }
            gone[f.key] = t
            // the first caption starts right of the record, the others under their film
            let left = f.x < 516 ? 542 : f.x + 12
            let after = model.films[(n + 1)...].first { !$0.gone }?.tx ?? 1262
            let width = max(70, (min(after, f.tx + z.width + (f.scene == .teeth ? 0 : 24)) - (f.tx < 516 ? 542 : f.tx + 12) - 6) * u)
            let key = "cap\(id)|\(Int(width))|\(Int(u * 100))"
            if let c = picture(key, { Self.caption(t, u: u, width: width) }) {
                o.append(Mark(id: "cap" + id, image: c.0, at: CGPoint(x: X(left), y: (z.height - 2 + (f.scene == .teeth ? 4 : 0)) * u), size: c.1, opacity: f.op))
            }
        }
        gone = gone.filter { k, _ in model.films.contains { $0.key == k } }
        // the mark: a stroke of grease pencil, the time beside it
        let m = X(24 + model.fraction * 1232), top = l.spineY
        if model.duration > 0, let i = picture("mark\(Int(u * 100))", { Self.stroke(width: 5 * u, height: 118 * u) }) {
            o.append(Mark(id: "mark", image: i.0, at: CGPoint(x: m - i.1.width / 2, y: top - 14 * u), size: i.1, opacity: markIn))
            if let s = model.sweep, markIn < 1 {
                o.append(Mark(id: "old mark", image: i.0, at: CGPoint(x: X(24 + s.fraction * 1232) - i.1.width / 2, y: top - 14 * u), size: i.1, opacity: 1 - markIn))
            }
            let time = Clock.format(model.t), size = max(21, 30 * u)
            if let t = picture("t" + time + "\(Int(size))", { Self.text(time, "Marck Script", size, RibsColor.pencil) }) {
                let right = m + 12 * u + t.1.width > X(1256)
                o.append(Mark(id: "time", image: t.0, at: CGPoint(x: right ? m - t.1.width - 8 * u : m + 12 * u, y: top - t.1.height + 2), size: t.1, opacity: markIn))
            }
            let full = Clock.format(model.duration)
            if let t = picture("d" + full + "\(Int(size))", { Self.text(full, "Fira Sans Condensed", max(13.5, 16 * u), RibsColor.ink) }), m < X(1256) - t.1.width - 60 * u {
                o.append(Mark(id: "full", image: t.0, at: CGPoint(x: X(1256) - t.1.width, y: top - t.1.height - 3), size: t.1, opacity: 1))
            }
            if let h = hint, abs(h - model.fraction) * 1232 > 78 {
                let s = Clock.format(h * model.duration)
                if let t = picture("h" + s, { Self.text(s, "Fira Sans Condensed", max(13.5, 16 * u), RibsColor.ink) }), X(24 + h * 1232) + t.1.width / 2 < X(1256) - 44 * u {
                    o.append(Mark(id: "hint", image: t.0, at: CGPoint(x: X(24 + h * 1232) - t.1.width / 2, y: top - t.1.height - 3), size: t.1, opacity: 1))
                }
            }
        }
        return o
    }
    /// The mark of the new track comes in on the left while the old one goes out where it stood.
    private var markIn: CGFloat { model.sweep.map { min(1, max(0, CGFloat(model.now - $0.began) / 0.5)) } ?? 1 }
    private var gone: [String: Next] = [:]            // captions of films that are flying away

    /// Small drawings, made once per content.
    private func picture(_ key: String, _ make: () -> (CGImage, CGSize)?) -> (CGImage, CGSize)? {
        if let p = pictures[key] { return p }
        if pictures.count > 120 { pictures = [:] }
        let p = make(); pictures[key] = p
        return p
    }
    private static func image(_ size: CGSize, _ draw: (CGContext) -> Void) -> (CGImage, CGSize)? {
        let s = max(2, NSScreen.main?.backingScaleFactor ?? 2), w = Int((size.width * s).rounded(.up)), h = Int((size.height * s).rounded(.up))
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: s, y: -s)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true); draw(c); NSGraphicsContext.current = old
        return c.makeImage().map { ($0, CGSize(width: CGFloat(w) / s, height: CGFloat(h) / s)) }
    }
    static func font(_ name: String, _ size: CGFloat) -> NSFont { NSFont(name: name, size: size) ?? .systemFont(ofSize: size) }
    private static func text(_ s: String, _ font: String, _ size: CGFloat, _ color: UInt32) -> (CGImage, CGSize)? {
        let a = NSAttributedString(string: s, attributes: [.font: Self.font(font, size), .foregroundColor: NSColor(Color(hex: color))])
        let z = a.size()
        return image(CGSize(width: z.width + 6, height: z.height)) { _ in a.draw(at: NSPoint(x: 2, y: 0)) }
    }
    private static func stroke(width: CGFloat, height: CGFloat) -> (CGImage, CGSize)? {
        image(CGSize(width: width * 2.4, height: height)) { c in
            c.setFillColor(NSColor(Color(hex: RibsColor.pencil)).cgColor)
            c.addPath(PencilLine(from: CGPoint(x: 0.5, y: 0), to: CGPoint(x: 0.5, y: 1), width: width, wobble: width * 0.14).path(in: CGRect(x: 0, y: 0, width: width * 2.4, height: height)).cgPath)
            c.fillPath()
        }
    }
    /// A star drawn with the grease pencil: ten strokes around, three across.
    private static func star(_ r: CGFloat) -> (CGImage, CGSize)? {
        let c = r * 1.25, w = r > 12 ? r * 0.184 : r * 0.26
        let p = (0..<10).map { i -> CGPoint in
            let a = (-90 + Double(i) * 36) * .pi / 180, q = (i % 2 == 1 ? 0.46 : 1) * r * (1 + CGFloat((i * 7 + 3) % 5 - 2) * 0.02)
            return CGPoint(x: c + q * cos(a), y: c + q * sin(a))
        }
        var lines = (0..<10).map { (p[$0], p[($0 + 1) % 10], w) }
        if r > 12 {
            for (a, b, x, y) in [(-0.42, 0.1, 0.12, -0.5), (-0.42, 0.44, 0.4, -0.24), (-0.02, 0.42, 0.44, 0.1)] {
                lines.append((CGPoint(x: c + a * r, y: c + b * r), CGPoint(x: c + x * r, y: c + y * r), w * 0.8))
            }
        }
        return image(CGSize(width: c * 2, height: c * 2)) { g in
            g.setFillColor(NSColor(Color(hex: RibsColor.pencil)).cgColor)
            for (i, l) in lines.enumerated() {
                g.addPath(PencilLine(from: l.0, to: l.1, width: l.2, wobble: 0.3, seed: UInt64(i + 3)).path(in: CGRect(x: 0, y: 0, width: 1, height: 1)).cgPath)
                g.fillPath()
            }
        }
    }
    private static func clip(_ u: CGFloat) -> (CGImage, CGSize)? {
        image(CGSize(width: 26 * u, height: 20 * u)) { c in
            c.setFillColor(NSColor(Color(hex: RibsColor.ink)).cgColor)
            c.addPath(CGPath(roundedRect: CGRect(x: 0, y: -4 * u, width: 26 * u, height: 24 * u), cornerWidth: 3 * u, cornerHeight: 3 * u, transform: nil)); c.fillPath()
            c.setFillColor(NSColor(Color(hex: RibsColor.rail)).cgColor); c.fill(CGRect(x: 9 * u, y: 7 * u, width: 8 * u, height: 7 * u))
        }
    }
    private static func caption(_ t: Next, u: CGFloat, width: CGFloat) -> (CGImage, CGSize)? {
        let cut = NSMutableParagraphStyle(); cut.lineBreakMode = .byTruncatingTail
        let ink = NSColor(Color(hex: RibsColor.ink)), a = max(13.5, 17 * u), b = max(12.5, 15 * u)
        let bold = NSFont(name: "FiraSansCondensed-SemiBold", size: a) ?? .boldSystemFont(ofSize: a)
        let one = NSAttributedString(string: t.title, attributes: [.font: bold, .foregroundColor: ink, .paragraphStyle: cut])
        let two = NSAttributedString(string: t.detail, attributes: [.font: font("Fira Sans Condensed", b), .foregroundColor: ink, .paragraphStyle: cut])
        let h1 = ceil(a * 1.22), h2 = ceil(b * 1.25)
        return image(CGSize(width: width, height: h1 + h2 + 6)) { _ in
            one.draw(with: CGRect(x: 0, y: 0, width: width, height: h1 + 6), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            two.draw(with: CGRect(x: 0, y: h1, width: width, height: h2 + 6), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        guard kind != .record else { return }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t); tracking = t
    }
    /// The record is only a picture: clicks go to what is under it.
    override func hitTest(_ point: NSPoint) -> NSView? { kind == .record ? nil : super.hitTest(point) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    /// Dragging along the spine seeks; it must not carry the mini player's window away.
    override var mouseDownCanMoveWindow: Bool { kind == .record }

    private func spineRect() -> CGRect {
        guard kind == .table else { return bounds }
        let l = plan
        return CGRect(x: l.ox + 24 * l.u, y: l.spineY, width: 1232 * l.u, height: 88 * l.u)
    }
    private func onSpine(_ p: CGPoint) -> Double? {
        let r = spineRect()
        return r.insetBy(dx: -4, dy: kind == .table ? 0 : -3).contains(p) && model.duration > 0 ? XMath.clamp(Double((p.x - r.minX) / r.width)) : nil
    }
    private func film(at p: CGPoint) -> String? {
        guard kind == .table else { return nil }
        let l = plan, x = Double((p.x - l.ox) / l.u), y = Double(p.y / l.u)
        return model.films.last { f in
            guard !f.gone else { return false }
            let z = f.scene.size, cap = f.x < 516 ? 542 : f.x
            return (x >= f.x && x <= f.x + z.width && y >= 0 && y <= z.height - 12) || (x >= cap && x <= f.x + z.width && y >= z.height - 12 && y <= z.height - 2 + 42 / Double(l.u))
        }?.key
    }

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    override func mouseMoved(with e: NSEvent) {
        let p = point(e), f = onSpine(p)
        let j = f.map { min(model.spine.n - 1, Int($0 * Double(model.spine.n))) } ?? -1
        let over = f == nil && !ScrollActivity.active ? film(at: p) : nil
        if j != model.hoverVertebra || hint != f { model.hoverVertebra = j; hint = f; wake() }
        if over != hovered { hovered = over; model.hoverFilm(over); wake() }
    }
    private var hovered: String?
    override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseExited(with e: NSEvent) {
        hint = nil; model.hoverVertebra = -1; hovered = nil; model.hoverFilm(nil); wake()
    }
    override func mouseDown(with e: NSEvent) {
        let p = point(e)
        if let f = onSpine(p), live { dragging = true; model.scrub(to: f); model.strike(at: f, -420); wake() }
        else if let k = film(at: p) { model.pressFilm(k); wake() }
        else { super.mouseDown(with: e) }
    }
    override func mouseDragged(with e: NSEvent) {
        guard dragging else { return }
        let r = spineRect(), f = XMath.clamp(Double((point(e).x - r.minX) / r.width))
        model.scrub(to: f); hint = nil; wake()
    }
    override func mouseUp(with e: NSEvent) {
        if dragging {
            dragging = false; holdUntil = CACurrentMediaTime() + 2       // keep the new place until the player confirms it
            onSeek(model.fraction); wake(); return
        }
        model.pressFilm(nil)
        if let k = film(at: point(e)), k == hovered || hovered == nil { onFilm(k) }
        wake()
    }

    // MARK: Accessibility: every film is a button

    private func refreshAccessibility() {
        guard kind == .table else { return }
        setAccessibilityElement(false)
        setAccessibilityChildren(next.map { n in
            let b = FilmButton(); b.setAccessibilityRole(.button); b.setAccessibilityParent(self)
            b.setAccessibilityLabel("Включить \(n.title), \(n.detail)")
            b.press = { [weak self] in self?.onFilm(n.key) }
            return b
        })
        for (i, x) in XRayModel.places(model.films.filter { !$0.gone }.map(\.scene)).enumerated() where i < next.count {
            let l = plan
            (accessibilityChildren()?[i] as? FilmButton)?.setAccessibilityFrameInParentSpace(NSRect(x: l.ox + x * l.u, y: 0, width: 160 * l.u, height: 220 * l.u))
        }
    }
    private final class FilmButton: NSAccessibilityElement {
        var press: () -> Void = {}
        override func accessibilityPerformPress() -> Bool { press(); return true }
    }
}

/// Where everything is on Home's light table for a page this wide. The mockup is 1280 units wide.
struct RibsLayout: Equatable {
    let width: CGFloat, tally: Bool
    var words: CGFloat = 0

    /// Points per unit, and the left edge of the composition (centred on a very wide page).
    var u: CGFloat { min(1.3, max(0.6, width / 1280)) }
    var ox: CGFloat { max(0, (width - 1280 * u) / 2) }

    var titleX: CGFloat { ox + 588 * u }
    /// Below the captions of the tallest film, which do not shrink with the page.
    var titleY: CGFloat { max(292 * u, 244 * u + max(17 * u, 13.5) * 1.2 + max(15 * u, 12.5) * 1.25 + 6) }
    var titleWidth: CGFloat { (tally ? 448 : 660) * u }
    var titleSize: CGFloat { max(56, 92 * u) }
    var artistSize: CGFloat { max(23, 34 * u) }
    var actionsY: CGFloat { max(464 * u, titleY + words + 14) }
    var tallyX: CGFloat { ox + 1052 * u }
    var spineY: CGFloat { max(548 * u, actionsY + 46 + 34) }
    var height: CGFloat { spineY + 88 * u + 24 }
}

// MARK: - SwiftUI

/// The spine as a seek bar (player bar, mini player).
struct SpineSeekBar: NSViewRepresentable {
    let clock: PlaybackClock
    let flow: TrackFlow
    let bars: [Double]
    var track = ""
    var ground = RibsColor.rail
    let onSeek: (Double) -> Void
    @AppStorage(Season.key) private var outfit = Season.Mode.season.rawValue

    func makeNSView(context: Context) -> XRayView { let v = XRayView(kind: .strip); v.bind(clock); v.bind(flow); return v }
    func updateNSView(_ v: XRayView, context: Context) {
        v.model.newYear = Season.dressed(outfit)
        v.ground = ground; v.trackKey = track; v.bars = bars; v.onSeek = onSeek
    }
}

/// The record alone (mini player).
struct RecordView: NSViewRepresentable {
    let clock: PlaybackClock
    let flow: TrackFlow
    let bars: [Double]
    let liked: Bool
    var track = ""
    var ground = RibsColor.lamp
    @AppStorage(Season.key) private var outfit = Season.Mode.season.rawValue

    func makeNSView(context: Context) -> XRayView { let v = XRayView(kind: .record); v.bind(clock); v.bind(flow); return v }
    func updateNSView(_ v: XRayView, context: Context) {
        v.model.newYear = Season.dressed(outfit)
        v.ground = ground; v.trackKey = track; v.bars = bars; v.model.setLiked(liked); v.wake()
    }
}

/// Home's light table: the record, the next films, the spine.
struct LightTable: NSViewRepresentable {
    let clock: PlaybackClock
    let flow: TrackFlow
    let track: String
    let live: Bool, liked: Bool
    let duration: Double
    let bars: [Double]
    let next: [XRayView.Next]
    let newYear: Bool
    let words: CGFloat
    let onSeek: (Double) -> Void
    let onFilm: (String) -> Void

    func makeNSView(context: Context) -> XRayView { let v = XRayView(kind: .table); v.bind(clock); v.bind(flow); return v }
    func updateNSView(_ v: XRayView, context: Context) {
        v.model.newYear = newYear; v.words = words
        v.trackKey = track; v.live = live; v.staticDuration = duration; v.bars = bars
        v.model.setLiked(liked); v.onSeek = onSeek; v.onFilm = onFilm
        v.setNext(next); v.wake()
    }
}
