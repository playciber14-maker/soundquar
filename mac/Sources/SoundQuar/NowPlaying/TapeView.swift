import AppKit
import Combine
import Metal
import QuartzCore

/// One track on the tape.
@MainActor
final class TapeFace {
    let song: NowSong
    var words: TapeWords?
    /// 0: only sound, 1: every line is in its place.
    var zoom = 0.0
    /// How much of the words is wanted, 0...1 (the queue may stand in their place). A track that leaves takes its words with it.
    var ink = 1.0
    /// The lines come when the sound has made room for them.
    var seen: Double { ink * max(0, (zoom - 0.35) / 0.65) }
    private(set) var map = TapeMap.plain
    fileprivate var letters: [Int: MTLTexture] = [:], tones: [Int: SIMD4<Float>] = [:]
    fileprivate var fringe: (CGImage, MTLTexture)?

    /// The song's own, kept here: it is read for every bar of every frame.
    fileprivate(set) var samples: [Float]?

    init(_ s: NowSong) { song = s; samples = s.samples }

    func settle() { map = words.map { $0.map.eased(zoom) } ?? .plain }
    var duration: Double { song.duration }

    /// Loudness at a second, 0...1.
    func loud(_ s: Double) -> Double {
        guard let b = samples, !b.isEmpty, duration > 0 else { return s < 0 || s > duration || samples == nil ? 0 : 0.14 }        // no picture of the sound: an even one
        guard s >= 0, s <= duration else { return 0 }
        let x = s / duration * Double(b.count - 1), i = Int(x), j = min(b.count - 1, i + 1), k = x - Double(i)
        return Double(b[i]) * (1 - k) + Double(b[j]) * k
    }
    func empty(at s: Double) -> Double { words.map { 1 - zoom * (1 - $0.empty(at: s)) } ?? 1 }
}

/// The cover, the sound and the words of the big screen, moved together by one clock. The buttons are SwiftUI's (NowView.swift).
final class TapeView: NSView {
    unowned let screen: NowScreen
    /// What stands to the right of the sound besides it: the queue, the question about words, words without seconds.
    var aside = false { didSet { if aside != oldValue { wake() } } }
    /// The lines are shown (the tab "Текст").
    var showsWords = true { didSet { if showsWords != oldValue { hover = nil; wake() } } }

    private let ground = CALayer(), art = CALayer(), metal = CAMetalLayer(), rail = CALayer(), fill = CALayer(), tip = CATextLayer(), tipBox = CALayer()
    private let coverPad = MovePad(), footPad = MovePad()
    private var front = CALayer()
    private(set) var plan = TapeLayout(CGSize(width: 1180, height: 780))
    private(set) var face: TapeFace?
    private(set) var clock = TapeClock()
    /// Points the view is away from the sound: what is left of a jump, and a look ahead with the wheel.
    private(set) var slip = 0.0, peek = 0.0
    private var peekUntil = 0.0
    /// How far the sound may reach out, 0...1.
    private(set) var wide = 1.0
    private var beat = 0.0, needle = 1.0
    /// The place of the tape in the hand.
    private var drag: (y: CGFloat, from: Double, moved: Bool, line: Int?)?
    private var held: Double?
    private var scrub: Double?
    private var railHover = false
    private var hover: Int?
    private var sung = -2
    /// "Выкл." and "Уменьшить движение": everything changes at once.
    private var still = false, calm = false
    private var shownAt = 0.0

    // the change of track
    static let roll = 0.72, patience = 0.6
    private struct Change { let old: TapeFace, oldY: Double, back: CALayer, dir: Double, from: Double; var at = 0.0; var p = 0.0 }
    private var change: Change?
    private var waiting: (song: NowSong, dir: Double, since: Double, y: Double)?

    private var subs: Set<AnyCancellable> = [], songSubs: Set<AnyCancellable> = []
    private var link: CADisplayLink?, timer: Timer?, last = 0.0
    private var tracking: NSTrackingArea?
    private(set) var framesDrawn = 0, frameTime = 0.0
    private let time: () -> Double
    var onSeek: (Double) -> Void = { _ in }

    private final class MovePad: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func isAccessibilityElement() -> Bool { false }
    }

    init(_ s: NowScreen, time: @escaping () -> Double = CACurrentMediaTime) {
        screen = s; self.time = time
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        let none = ["position", "bounds", "contents", "opacity", "hidden", "transform", "backgroundColor", "sublayers", "cornerRadius", "contentsScale", "string", "foregroundColor", "onOrderIn", "onOrderOut"].reduce(into: [String: CAAction]()) { $0[$1] = NSNull() }
        for l in [ground, metal, art, front, rail, fill, tipBox, tip] { l.anchorPoint = .zero; l.actions = none }
        metal.anchorPoint = CGPoint(x: 0, y: 0.5)
        metal.pixelFormat = TapeEngine.format; metal.framebufferOnly = true; metal.isOpaque = false
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        art.masksToBounds = true
        front.contentsGravity = .resizeAspectFill; front.masksToBounds = true
        for l in [ground, metal, art, rail, fill, tipBox] { layer?.addSublayer(l) }
        art.addSublayer(front); tipBox.addSublayer(tip); tipBox.opacity = 0; tipBox.cornerRadius = 5
        tip.fontSize = 13; tip.alignmentMode = .center; tip.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        addSubview(coverPad); addSubview(footPad)
        TapeEngine.prepare()
        NotificationCenter.default.publisher(for: TapeEngine.ready).receive(on: RunLoop.main).sink { [weak self] _ in self?.needsLayout = true; if TapeEngine.unavailable { self?.stopLoop() }; self?.wake() }.store(in: &subs)
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification).receive(on: RunLoop.main).sink { [weak self] n in
            if let self, n.object as? NSWindow === self.window { self.wake() }
        }.store(in: &subs)
        if let gate = MotionGate.current {
            gate.$level.combineLatest(gate.$reduceMotion).sink { [weak self] level, reduce in
                guard let self else { return }
                self.still = level == .off || reduce; self.calm = level != .full
                self.stopLoop(); self.wake()
            }.store(in: &subs)
        }
        colours()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Colours

    private var tokens: DesignTokens { SQDesign.tokens }
    private var paper: RGB { RGB(hex: tokens.contentTop) }
    /// The sound to come: the only colour the themes do not have.
    static func barColour(_ p: DesignPreset) -> RGB { RGB(hex: p == .white ? 0xc2c2c2 : p == .gray ? 0x6e6e6e : 0x4a4a4a) }
    private func colours() {
        ground.backgroundColor = paper.ns.cgColor
        art.backgroundColor = NSColor(hex: tokens.surface).cgColor
        rail.backgroundColor = NSColor(hex: tokens.divider).cgColor
        fill.backgroundColor = accent.ns.cgColor
        tipBox.backgroundColor = paper.ns.cgColor
        tip.foregroundColor = NSColor(hex: tokens.textPrimary).cgColor
    }
    private var accent: RGB { face?.song.look?.accent ?? RGB(hex: tokens.textPrimary) }

    // MARK: The track

    /// `dir`: 1 the next one comes from below, -1 the one before from above, 0 at once.
    func show(_ song: NowSong, direction dir: Double) {
        let now = time()
        guard face != nil, dir != 0, !still, !AppMode.stillBackdrop, window != nil else { put(song); wake(); return }
        waiting = (song, dir, now, waiting?.y ?? viewY(now))
        clock.restart(screen.reported.position, playing: screen.reported.playing, now)
        slip = 0; peek = 0; drag = nil; held = nil; scrub = nil; hover = nil
        song.$look.receive(on: RunLoop.main).sink { [weak self] _ in self?.wake() }.store(in: &songSubs)
        wake()
    }

    /// Takes the place of what is shown without a movement.
    private func put(_ song: NowSong) {
        endChange(); waiting = nil
        face = TapeFace(song); face?.ink = showsWords ? 1 : 0
        clock.restart(screen.reported.position, playing: screen.reported.playing, time())
        slip = 0; peek = 0; drag = nil; held = nil; scrub = nil; hover = nil; sung = -2
        follow(song)
        if let w = lyrics() { set(w); face?.zoom = 1; face?.settle() }
        picture(front, song); colours()
    }

    private func follow(_ song: NowSong) {
        songSubs = []
        song.$look.dropFirst().receive(on: RunLoop.main).sink { [weak self, weak song] _ in
            guard let self, let song, self.face?.song === song else { return }
            self.picture(self.front, song); self.colours(); self.wake()
        }.store(in: &songSubs)
        song.$samples.receive(on: RunLoop.main).sink { [weak self, weak song] s in
            guard let self, let song, self.face?.song === song else { return }
            self.face?.samples = s; self.wake()
        }.store(in: &songSubs)
    }

    private func picture(_ l: CALayer, _ song: NowSong) {
        l.contents = song.look?.image ?? song.quick ?? NowSong.blank(NSColor(hex: tokens.surface), NSColor(hex: tokens.textMuted))
    }

    /// The new track has its picture (or nobody waits any longer): the tape rolls.
    private func begin(_ w: (song: NowSong, dir: Double, since: Double, y: Double)) {
        guard let old = face else { put(w.song); return }
        waiting = nil
        let from = change.map { ($0.dir + $0.from) * (1 - $0.p) } ?? 0                  // in the middle of a roll it goes on from there
        endChange()
        let back = front, new = CALayer()
        new.anchorPoint = .zero; new.actions = back.actions; new.contentsGravity = .resizeAspectFill; new.masksToBounds = true
        new.frame = CGRect(x: 0, y: 0, width: plan.cover, height: plan.cover)
        front = new
        art.addSublayer(new)
        change = Change(old: old, oldY: w.y, back: back, dir: w.dir, from: from)
        face = TapeFace(w.song); face?.ink = showsWords ? 1 : 0
        sung = -2; needle = 0
        follow(w.song)
        if let l = lyrics() { set(l); face?.zoom = 1; face?.settle() }
        picture(new, w.song); colours()
    }
    private func endChange() {
        guard let c = change else { return }
        c.back.removeFromSuperlayer(); front.position = .zero
        change = nil
    }
    private static func ease(_ u: Double) -> Double { let u = min(1, max(0, u)); return u < 0.5 ? 8 * pow(u, 4) : 1 - pow(-2 * u + 2, 4) / 2 }

    // MARK: Words

    private func lyrics() -> [LyricLine]? {
        guard let face, screen.lyrics.song?.id == face.song.track.id, case .ready(.timed(let l)) = screen.lyrics.state else { return nil }
        return l
    }
    /// The words came, or went.
    func wordsChanged() {
        guard let face, waiting == nil else { return }
        let l = lyrics()
        guard (l == nil) != (face.words == nil) else { return }
        if let l { set(l); if still || AppMode.stillBackdrop { face.zoom = 1 } } else { face.words = nil; face.zoom = 0; face.letters = [:]; face.tones = [:] }
        face.settle()
        sung = -2
        wake()
    }
    private func set(_ l: [LyricLine]) {
        guard let face else { return }
        face.words = TapeWords(l, font: plan.font, width: plan.textWidth, duration: face.duration)
        face.letters = [:]; face.tones = [:]
    }

    // MARK: Time

    func report(_ p: Double, playing: Bool) {
        let now = time(), before = viewY(now)
        if clock.report(p, playing: playing, now), waiting == nil, held == nil { slip = clamped(before - peek - (face?.map.y(at: clock.value(now)) ?? 0)) }
        wake()
    }
    /// The user chose a second (a line, a place on the tape or on the line under the cover, a key).
    func go(to s: Double) {
        guard let face else { return }
        let now = time(), before = viewY(now), t = min(max(0, face.duration - 0.2), max(0, s))
        clock.hold(t, now); held = nil; peek = 0
        slip = clamped(before - face.map.y(at: t))
        wake()
    }
    /// A long way back is not run through line by line.
    private func clamped(_ d: Double) -> Double { still ? 0 : min(1.5, max(-1.5, d / Double(plan.size.height))) * Double(plan.size.height) }

    /// Which place of the tape is at the needle.
    private func viewY(_ now: Double) -> Double {
        guard let face else { return 0 }
        if let held { return face.map.y(at: held) }
        if let scrub { return face.map.y(at: scrub * face.duration) }
        return face.map.y(at: still ? shownAt : clock.value(now)) + slip + peek
    }
    /// The second shown in numbers.
    private func shown(_ now: Double) -> Double {
        let t = held ?? scrub.map { $0 * (face?.duration ?? 0) } ?? clock.value(now)
        return min(max(0, t), face?.duration ?? 0)
    }

    // MARK: The loop

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    private var drawsStill: Bool { AppMode.stillBackdrop || TapeEngine.unavailable }
    /// Frames a second. Without Metal every frame is drawn by the processor, so there are few of them.
    private var rate: Float { still || TapeEngine.unavailable ? 10 : calm ? 30 : 60 }
    private var canBeSeen: Bool {
        guard let w = window, !isHiddenOrHasHiddenAncestor, bounds.width > 1 else { return false }
        return w.occlusionState.contains(.visible) || XRayView.unseen && w.isVisible
    }

    func wake() {
        if AppMode.stillBackdrop { step(time()); needsDisplay = true; return }
        guard canBeSeen else { stopLoop(); return }
        if XRayView.unseen {
            if timer == nil { timer = .scheduledTimer(withTimeInterval: 1 / Double(rate), repeats: true) { [weak self] _ in MainActor.assumeIsolated { if let self { self.frame(at: self.time()) } } } }
            return
        }
        if link == nil {
            link = displayLink(target: self, selector: #selector(tick(_:)))
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: rate < 30 ? 8 : rate < 60 ? 24 : 30, maximum: max(30, rate), preferred: rate)
            link?.add(to: .main, forMode: .common)
        }
        link?.isPaused = false
    }
    private func stopLoop() { link?.invalidate(); link = nil; timer?.invalidate(); timer = nil; last = 0 }
    private func rest() { link?.isPaused = true; timer?.invalidate(); timer = nil; last = 0 }
    @objc private func tick(_ l: CADisplayLink) { frame(at: l.targetTimestamp) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { stopLoop() } else { wake() } }

    func frame(at now: Double) {
        guard canBeSeen else { stopLoop(); return }
        let t0 = CACurrentMediaTime()
        let moving = step(now)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        place(now)
        CATransaction.commit()
        if TapeEngine.unavailable { needsDisplay = true } else { draw(now) }
        framesDrawn += 1; frameTime += CACurrentMediaTime() - t0
        if !moving { rest() }
    }

    /// One step of everything that moves. false: nothing will be different at the next one.
    @discardableResult
    func step(_ now: Double) -> Bool {
        let dt = last > 0 ? min(0.1, max(0, now - last)) : 1.0 / 60
        last = now
        guard let face else { return false }
        if let w = waiting { if w.song.look != nil || w.song.failed || now - w.since > Self.patience { begin(w) } }
        let face1 = self.face ?? face, t = clock.value(now)
        var moving = clock.playing || waiting != nil || drag != nil || scrub != nil
        func go(_ v: inout Double, _ to: Double, _ tau: Double) {
            if still || AppMode.stillBackdrop || abs(v - to) < 0.004 { v = to } else { v += (to - v) * (1 - exp(-dt / tau)); moving = true }
        }
        if change != nil {
            change!.at += dt
            if change!.at >= Self.roll || still { endChange() } else { change!.p = Self.ease(change!.at / Self.roll) }
            moving = true
        }
        if aside || face1.words == nil || face1.zoom > 0.9 { go(&wide, aside ? 0 : 1, 0.13) }        // the words take the place first
        if waiting == nil { go(&face1.ink, showsWords ? 1 : 0, 0.08) }
        if aside, let old = change?.old { go(&old.ink, 0, 0.08) }
        go(&needle, change == nil ? 1 : 0, 0.07)
        go(&beat, clock.playing && !calm ? face1.loud(t) : 0, 0.05)
        if face1.words != nil, face1.zoom < 1 {                           // the words have just come: the tape makes room for them
            go(&face1.zoom, 1, 0.16)
            face1.settle()                                                  // what sounds now stays at the needle
        }
        if still || AppMode.stillBackdrop {
            // once a second, and at once when another line is sung
            let l = face1.words?.line(at: t) ?? -1
            if abs(t - shownAt) >= 1 || l != sung || !clock.playing || AppMode.stillBackdrop { shownAt = t }
            slip = 0
        } else {
            slip *= exp(-dt / 0.09)
            if abs(slip) < 0.05 { slip = 0 } else { moving = true }
        }
        if peek != 0 {
            moving = true
            if now > peekUntil, drag == nil { peek *= exp(-dt / 0.12); if abs(peek) < 0.5 || still { peek = 0 } }
        }
        if tones(dt, now) { moving = true }
        let s = Int(shown(now))
        if screen.time.second != s { screen.time.second = s }
        return moving
    }

    /// Colours of the lines go over to what they should be.
    private func tones(_ dt: Double, _ now: Double) -> Bool {
        guard waiting == nil else { return false }                       // the old words stay as they were
        guard let face, let w = face.words else { sung = -1; return false }
        let t = held ?? scrub.map { $0 * face.duration } ?? clock.value(now)
        let k = w.line(at: t)
        if k != sung { sung = k; if k >= 0 { NSAccessibility.post(element: self, notification: .valueChanged) } }
        let over = k >= 0 && (w.lines[k].until.map { t > $0 } ?? false)
        let mute = RGB(hex: tokens.textMuted).simd, light = RGB(hex: tokens.textPrimary).simd
        var past = mute; past.w = 0.74
        var moving = false
        for i in visible(face, viewY(now), 0) {
            let to = i == k && !over ? accent.simd : i == hover ? light : i <= k ? past : mute
            let was = face.tones[i] ?? to, d = to - was
            if still || (d * d).sum() < 0.0002 { face.tones[i] = to } else { face.tones[i] = was + d * Float(1 - exp(-dt / 0.08)); moving = true }
        }
        return moving
    }

    // MARK: Drawing

    /// Lines that are in the window when the place `y` of the tape is at the needle, `off` points lower.
    private func visible(_ f: TapeFace, _ y: Double, _ off: Double) -> [Int] {
        guard let w = f.words, !w.lines.isEmpty else { return [] }
        let from = y - Double(plan.needle) - off - 200, to = from + Double(plan.size.height) + 260
        var i = max(0, w.line(at: f.map.t(at: from)))
        var out: [Int] = []
        while i < w.lines.count, w.top(i, f.map) < to { out.append(i); i += 1 }
        return out
    }

    /// Bars of the sound: x, y, length and height in points from the cover's right edge.
    private func bars(_ f: TapeFace, _ y: Double, _ off: Double, _ add: (CGRect) -> Void) {
        let step = Double(TapeLayout.step), thick = Double(TapeLayout.thick), h = Double(plan.size.height), at = Double(plan.needle) + off
        let end = f.map.y(at: f.duration)
        let i0 = max(0, Int(floor((y - at - 10) / step))), i1 = min(Int(max(0, end) / step), Int(ceil((y - at + h + 10) / step)))
        guard i0 <= i1 else { return }
        for i in i0...i1 {
            let place = Double(i) * step, sy = place - y + at, s = f.map.t(at: place)
            let near = exp(-pow((sy - at) / 20, 2))
            let l = max(3, reach(f, s) * f.loud(s) * (1 + near * 0.3 * beat))
            add(CGRect(x: 0, y: sy, width: l, height: thick))
        }
    }
    /// How far a full sound goes at this second.
    private func reach(_ f: TapeFace, _ s: Double) -> Double {
        let thin = Double(TapeLayout.thin)
        return thin + (Double(plan.wide) - thin) * f.empty(at: s) * wide
    }

    /// What is drawn: the track, its place of the tape at the needle, how many points lower it stands. Two while a track changes.
    private var tapes: [(TapeFace, y: Double, off: Double)] {
        guard let face else { return [] }
        let now = last > 0 ? last : time(), far = Double(plan.size.height) * 1.02
        let y = waiting?.y ?? viewY(now)
        guard let c = change else { return [(face, y, 0)] }
        let gone = c.from * (1 - c.p) - c.dir * c.p, come = (c.dir + c.from) * (1 - c.p)
        return [(c.old, c.oldY, gone * far), (face, y, come * far)]
    }

    /// Bars of the last pictures; nothing is allocated for a frame.
    private var store: [MTLBuffer] = [], turn = 0, used = 0
    private static let room = 2048
    private let pass: MTLRenderPassDescriptor = {
        let p = MTLRenderPassDescriptor(), a = p.colorAttachments[0]!
        a.loadAction = .clear; a.storeAction = .store; a.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        return p
    }()

    private func draw(_ now: Double) {
        guard let e = TapeEngine.shared, bounds.width > 1 else { return }
        if metal.device == nil { metal.device = e.device }
        let size = CGSize(width: max(1, plan.waveWidth * scale), height: max(1, plan.size.height * scale))
        if metal.drawableSize != size { metal.drawableSize = size; metal.contentsScale = scale }
        guard let target = metal.nextDrawable(), let buffer = e.queue.makeCommandBuffer() else { return }
        if store.isEmpty { store = (0..<4).compactMap { _ in e.device.makeBuffer(length: Self.room * MemoryLayout<TapeEngine.Quad>.stride) } }
        guard store.count == 4 else { return }
        turn = (turn + 1) % 4; used = 0                       // three pictures at most are on their way, so this one is free
        pass.colorAttachments[0].texture = target.texture
        guard let c = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        for (f, y, off) in tapes { encode(e, c, f, y, off) }
        c.endEncoding()
        if metal.presentsWithTransaction { buffer.commit(); buffer.waitUntilScheduled(); target.present() } else { buffer.present(target); buffer.commit() }
    }

    private func encode(_ e: TapeEngine, _ c: MTLRenderCommandEncoder, _ f: TapeFace, _ y: Double, _ off: Double) {
        var u = TapeEngine.Uni()
        let top = change == nil ? -10 : off, h = Double(plan.size.height)
        u.view = SIMD4(Float(plan.waveWidth), Float(h), Float(scale), Float(Double(plan.needle) + off))
        u.bar = Self.barColour(SQDesign.preset).simd
        u.cover = SIMD4(Float(plan.cover), Float(off), Float(TapeLayout.fadeTop), Float(TapeLayout.fadeBottom))
        u.clip = SIMD4(1, Float(top), Float(change == nil ? h + 10 : off + h), 0)
        let buf = store[turn], from = used, quads = buf.contents().bindMemory(to: TapeEngine.Quad.self, capacity: Self.room)
        bars(f, y, off) { r in
            guard used < Self.room else { return }
            quads[used] = .init(rect: SIMD4(-2, Float(r.minY), Float(r.width) + 2, Float(r.height)), color: SIMD4()); used += 1
        }
        if let look = f.song.look, f.fringe?.0 !== look.fringe, let t = e.picture(look.fringe) { f.fringe = (look.fringe, t) }
        if used > from {
            c.setRenderPipelineState(f.fringe == nil ? e.flat : e.bars)
            if f.fringe == nil {                          // no picture yet: the played sound in the colour of the letters
                let at = plan.needle + CGFloat(off), a = accent.simd, b = u.bar
                for i in from..<used { quads[i].color = CGFloat(quads[i].rect.y) < at ? a : b }
            } else { c.setFragmentTexture(f.fringe!.1, index: 0) }
            c.setVertexBuffer(buf, offset: from * MemoryLayout<TapeEngine.Quad>.stride, index: 0)
            c.setVertexBytes(&u, length: MemoryLayout<TapeEngine.Uni>.stride, index: 1); c.setFragmentBytes(&u, length: MemoryLayout<TapeEngine.Uni>.stride, index: 1)
            c.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: used - from)
        }
        if f === face, change == nil, needle > 0.01 {
            var line = needleLine(f, y), k = RGB(hex: tokens.textPrimary).simd
            k.w = Float(needle); line.origin.x = -2; line.size.width += 2
            var q = TapeEngine.Quad(rect: SIMD4(Float(line.minX), Float(line.minY), Float(line.width), Float(line.height)), color: k)
            c.setRenderPipelineState(e.flat)
            c.setVertexBytes(&q, length: MemoryLayout<TapeEngine.Quad>.stride, index: 0)
            c.setVertexBytes(&u, length: MemoryLayout<TapeEngine.Uni>.stride, index: 1); c.setFragmentBytes(&u, length: MemoryLayout<TapeEngine.Uni>.stride, index: 1)
            c.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        guard let w = f.words, f.seen > 0.01 else { return }
        u.clip.x = Float(f.seen)
        c.setRenderPipelineState(e.text)
        c.setVertexBytes(&u, length: MemoryLayout<TapeEngine.Uni>.stride, index: 1); c.setFragmentBytes(&u, length: MemoryLayout<TapeEngine.Uni>.stride, index: 1)
        let seen = visible(f, y, off), x = Float(plan.textX - plan.cover)
        if f.letters.count > seen.count + 24 { let keep = Set(seen); f.letters = f.letters.filter { keep.contains($0.key) } }
        for i in seen {
            if f.letters[i] == nil { f.letters[i] = e.letters(w, i, scale: scale) }
            guard let t = f.letters[i] else { continue }
            let sy = w.top(i, f.map) - y + Double(plan.needle) + off
            var q = TapeEngine.Quad(rect: SIMD4(x, Float(sy), Float(Double(t.width) / Double(scale)), Float(Double(t.height) / Double(scale))), color: f.tones[i] ?? RGB(hex: tokens.textMuted).simd)
            c.setVertexBytes(&q, length: MemoryLayout<TapeEngine.Quad>.stride, index: 0)
            c.setFragmentTexture(t, index: 0)
            c.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    /// The line from the cover to the words at this very moment.
    private func needleLine(_ f: TapeFace, _ y: Double) -> CGRect {
        CGRect(x: 0, y: plan.needle - 1, width: (reach(f, f.map.t(at: y)) + 14).rounded(), height: 2)
    }

    /// Layers that are not part of the picture: the covers and the line under them.
    private func place(_ now: Double) {
        if let c = change {
            c.back.position.y = plan.cover * CGFloat(c.from * (1 - c.p) - c.dir * c.p)
            front.position.y = plan.cover * CGFloat((c.dir + c.from) * (1 - c.p))
        }
        let d = max(0.001, face?.duration ?? 1), f = min(1, max(0, shown(now) / d)), h: CGFloat = railHover || scrub != nil ? 9 : 5
        let line = CGRect(x: 0, y: plan.cover - (h - 5) / 2, width: plan.cover, height: h), done = (plan.cover * CGFloat(f) * scale).rounded() / scale
        if rail.frame != line { rail.frame = line }                                     // a layer that did not change costs nothing
        let part = CGRect(x: 0, y: line.minY, width: done, height: h)
        if fill.frame != part { fill.frame = part }
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let new = TapeLayout(bounds.size), first = ground.bounds.isEmpty
        if new != plan || first {
            let words = new.font != plan.font || new.textWidth != plan.textWidth
            endChange()
            plan = new
            if words, let face, let l = lyrics(), face.words != nil { set(l); face.settle() }
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ground.frame = bounds
        art.bounds = CGRect(x: 0, y: 0, width: plan.cover, height: plan.cover); art.position = .zero
        front.frame = art.bounds
        metal.bounds = CGRect(x: 0, y: 0, width: plan.waveWidth, height: plan.size.height)
        metal.position = CGPoint(x: plan.cover, y: plan.size.height / 2)
        coverPad.frame = CGRect(x: 0, y: 0, width: plan.cover, height: plan.cover - 9)
        footPad.frame = CGRect(x: 0, y: plan.cover + 9, width: plan.cover, height: max(0, plan.size.height - plan.cover - 9))
        place(time())
        for l in [ground, metal, art, rail, fill, tipBox] { l.isHidden = drawsStill }          // then draw(_:) does it all
        CATransaction.commit()
        if AppMode.stillBackdrop { step(time()); needsDisplay = true; return }
        if inLiveResize, !drawsStill, canBeSeen {                        // the picture keeps up with the edge of the window
            metal.presentsWithTransaction = true; draw(time()); metal.presentsWithTransaction = false
        }
        wake()
        if first { screen.placed() }
    }

    /// Preview pictures, the picture for the blur under the player card, and a Mac without Metal.
    override func draw(_ dirty: NSRect) {
        guard drawsStill || XRayView.snapshot, let c = NSGraphicsContext.current?.cgContext, let face else { return }
        c.setFillColor(paper.ns.cgColor); c.fill(bounds)
        let side = CGRect(x: 0, y: 0, width: plan.cover, height: plan.cover)
        func image(_ i: CGImage, _ r: CGRect) { c.saveGState(); c.translateBy(x: r.minX, y: r.maxY); c.scaleBy(x: 1, y: -1); c.interpolationQuality = .high; c.draw(i, in: CGRect(origin: .zero, size: r.size)); c.restoreGState() }
        c.setFillColor(NSColor(hex: tokens.surface).cgColor); c.fill(side)
        c.saveGState(); c.clip(to: side)
        for (f, _, off) in tapes { if let i = f.song.look?.image ?? NowSong.blank(NSColor(hex: tokens.surface), NSColor(hex: tokens.textMuted)) { image(i, side.offsetBy(dx: 0, dy: CGFloat(off / 1.02) * plan.cover / max(1, plan.size.height))) } }
        c.restoreGState()
        for (f, y, off) in tapes {
            var past: [CGRect] = [], next: [CGRect] = []
            let at = plan.needle + CGFloat(off)
            bars(f, y, off) { r in
                let r = r.offsetBy(dx: plan.cover, dy: 0)
                if r.maxY <= at { past.append(r) } else if r.minY >= at { next.append(r) } else {
                    past.append(CGRect(x: r.minX, y: r.minY, width: r.width, height: at - r.minY)); next.append(CGRect(x: r.minX, y: at, width: r.width, height: r.maxY - at))
                }
            }
            c.setFillColor(Self.barColour(SQDesign.preset).ns.cgColor); c.fill(next)
            if let look = f.song.look, !past.isEmpty { c.saveGState(); c.clip(to: past); image(look.fringe, CGRect(x: plan.cover, y: CGFloat(off), width: plan.cover, height: plan.cover)); c.restoreGState() }
            else { c.setFillColor(accent.ns.cgColor); c.fill(past) }
            if f === face, change == nil { c.setFillColor(NSColor(hex: tokens.textPrimary).cgColor); c.fill(needleLine(f, y).offsetBy(dx: plan.cover, dy: 0)) }
            guard let w = f.words, f.seen > 0.01 else { continue }
            for i in visible(f, y, off) {
                let sy = CGFloat(w.top(i, f.map) - y) + at, tone = f.tones[i] ?? RGB(hex: tokens.textMuted).simd, mid = sy + w.lines[i].size.height / 2
                let fade = min(1, max(0, mid / TapeLayout.fadeTop)) * min(1, max(0, (plan.size.height - mid) / TapeLayout.fadeBottom))
                c.saveGState()
                c.translateBy(x: plan.textX, y: sy + w.lines[i].size.height); c.scaleBy(x: 1, y: -1)
                c.setFillColor(CGColor(srgbRed: CGFloat(tone.x), green: CGFloat(tone.y), blue: CGFloat(tone.z), alpha: CGFloat(tone.w) * fade * CGFloat(f.seen)))
                w.draw(i, in: c, height: w.lines[i].size.height)
                c.restoreGState()
            }
        }
        c.setFillColor(NSColor(hex: tokens.divider).cgColor); c.fill(rail.frame)
        c.setFillColor(accent.ns.cgColor); c.fill(fill.frame)
    }

    // MARK: Opening and closing

    private static let settle = CAMediaTimingFunction(controlPoints: 0.22, 0.8, 0.2, 1)
    static let openTime = 0.46, closeTime = 0.34

    /// The small cover of the player bar (`from`, in this view) grows into the corner.
    func open(from: CGRect?) {
        guard !still, let from, from.width > 1, window != nil else { return }
        let k = from.width / plan.cover
        func add(_ l: CALayer, _ key: String, _ a: Any, _ b: Any, _ s: Double, after: Double = 0) {
            let x = CABasicAnimation(keyPath: key)
            x.fromValue = a; x.toValue = b; x.duration = s; x.beginTime = CACurrentMediaTime() + after; x.fillMode = .backwards; x.timingFunction = Self.settle
            l.add(x, forKey: "open " + key)
        }
        let small = CATransform3DScale(CATransform3DMakeTranslation(from.minX, from.minY, 0), k, k, 1)
        add(art, "transform", small, CATransform3DIdentity, Self.openTime)
        add(art, "cornerRadius", 12 / k, 0, Self.openTime)
        add(ground, "opacity", 0, 1, 0.22)
        add(metal, "opacity", 0, 1, 0.42, after: 0.09); add(metal, "transform.scale.x", 0.001, 1, 0.42, after: 0.09)
        for l in [rail, fill] { add(l, "opacity", 0, 1, 0.3, after: 0.26) }
    }

    /// Back into the player bar. The view stays as it is at the end and is taken away then.
    func close(to: CGRect?) {
        let to = still ? nil : to
        func add(_ l: CALayer, _ key: String, _ from: Any, _ b: Any, _ s: Double, _ f: CAMediaTimingFunction) {
            let x = CABasicAnimation(keyPath: key)
            x.fromValue = from; x.toValue = b; x.duration = s; x.fillMode = .forwards; x.isRemovedOnCompletion = false; x.timingFunction = f
            l.removeAnimation(forKey: "open " + key); l.add(x, forKey: "close " + key)
        }
        let plain = CAMediaTimingFunction(name: .linear), curve = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
        func seen(_ l: CALayer) -> CALayer { l.presentation() ?? l }
        for l in [metal, rail, fill, tipBox] { add(l, "opacity", seen(l).opacity, 0, 0.13, plain) }
        add(ground, "opacity", seen(ground).opacity, 0, to == nil ? 0.18 : 0.3, curve)
        guard let to, to.width > 1 else { add(art, "opacity", 1, 0, 0.18, plain); return }
        let k = to.width / plan.cover, p = seen(art)
        add(art, "transform", p.transform, CATransform3DScale(CATransform3DMakeTranslation(to.minX, to.minY, 0), k, k, 1), Self.closeTime, curve)
        add(art, "cornerRadius", p.cornerRadius, 12 / k, Self.closeTime, curve)
    }

    // MARK: The tape in the hand

    private enum Zone { case rail, tape, none }
    private func zone(_ p: CGPoint) -> Zone { p.x < plan.cover ? (abs(p.y - plan.cover - 2) <= 9 ? .rail : .none) : .tape }
    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    /// The line under a point of the view.
    func line(at p: CGPoint) -> Int? {
        guard let face, let w = face.words, showsWords, change == nil, waiting == nil, p.x >= plan.textX - 6, p.y > 40, p.y < plan.size.height - 40 else { return nil }
        let y = viewY(time()) + Double(p.y - plan.needle)
        return visible(face, viewY(time()), 0).first { i in let top = w.top(i, face.map); return y >= top && y <= top + Double(w.lines[i].size.height) && p.x <= plan.textX + w.lines[i].size.width + 6 }
    }

    override func mouseDown(with e: NSEvent) { press(point(e)) }
    override func mouseDragged(with e: NSEvent) { pull(point(e)) }
    override func mouseUp(with e: NSEvent) { release(point(e)) }

    func press(_ p: CGPoint) {
        guard let face, change == nil, waiting == nil, face.duration > 0 else { return }
        switch zone(p) {
        case .rail: scrub = min(1, max(0, Double(p.x / plan.cover))); showTip(p)
        case .tape: let now = time(); drag = (p.y, viewY(now), false, line(at: p)); held = nil
        case .none: return
        }
        wake()
    }
    func pull(_ p: CGPoint) {
        guard let face else { return }
        if scrub != nil { scrub = min(1, max(0, Double(p.x / plan.cover))); showTip(p); wake(); return }
        guard var d = drag else { return }
        if !d.moved, abs(p.y - d.y) < 4 { return }
        if !d.moved { NSCursor.closedHand.set() }
        d.moved = true; drag = d
        held = min(max(0, face.duration - 0.2), max(0, face.map.t(at: d.from - Double(p.y - d.y))))
        peek = 0; slip = 0
        wake()
    }
    func release(_ p: CGPoint) {
        guard let face else { return }
        if let s = scrub { scrub = nil; seek(s * face.duration); if zone(p) != .rail { railHover = false; hideTip() }; return }
        guard let d = drag else { return }
        drag = nil
        if d.moved, let t = held { NSCursor.openHand.set(); seek(t); return }
        if let i = d.line, let w = face.words { seek(w.lines[i].t); return }
        seek(face.map.t(at: d.from + Double(p.y - plan.needle)))
    }
    private func seek(_ t: Double) { go(to: t); onSeek(clock.value(time())) }

    override func scrollWheel(with e: NSEvent) {
        guard zone(point(e)) == .tape else { return }
        look(-Double(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 1 : 14))
    }
    /// Looks ahead or back without moving the sound; comes back by itself.
    func look(_ d: Double) {
        guard let face, d != 0, drag == nil, change == nil else { return }
        let y = face.map.y(at: clock.value(time()))
        peek = min(face.map.y(at: face.duration) - y, max(-y, peek + d)); peekUntil = time() + 2.6
        wake()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t); tracking = t
    }
    override func mouseMoved(with e: NSEvent) {
        let p = point(e)
        guard drag == nil, scrub == nil else { return }
        guard window?.contentView?.hitTest(e.locationInWindow) === self else { leave(); return }        // something lies over it here
        let z = zone(p), l = z == .tape ? line(at: p) : nil
        if l != hover { hover = l; wake() }
        (z == .none ? NSCursor.arrow : z == .rail || l != nil ? .pointingHand : .openHand).set()
        if (z == .rail) != railHover { railHover = z == .rail; wake(); if !railHover { hideTip() } }
        if z == .rail { showTip(p) }
    }
    override func mouseExited(with e: NSEvent) { if drag == nil, scrub == nil { leave() } }
    private func leave() { if hover != nil || railHover { hover = nil; railHover = false; hideTip(); wake() } }

    private func showTip(_ p: CGPoint) {
        let f = min(1, max(0, p.x / plan.cover)), w: CGFloat = 52
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tip.string = Clock.format(Double(f) * (face?.duration ?? 0)); tip.contentsScale = scale
        tipBox.frame = CGRect(x: min(plan.cover - w - 6, max(6, f * plan.cover - w / 2)), y: plan.cover - 34, width: w, height: 22)
        tip.frame = CGRect(x: 0, y: 3, width: w, height: 18)
        tipBox.opacity = 1
        CATransaction.commit()
    }
    private func hideTip() { CATransaction.begin(); CATransaction.setDisableActions(true); tipBox.opacity = 0; CATransaction.commit() }

    // MARK: Accessibility: the line that is sung

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { face?.words == nil ? "Звук трека" : "Текст песни" }
    override func accessibilityValue() -> Any? { guard let w = face?.words, sung >= 0, sung < w.lines.count else { return nil }; return w.lines[sung].text }

    /// Checks.
    var state: (change: Bool, waiting: Bool, sung: Int, y: Double, shown: Double, covers: Int, asleep: Bool) {
        (change != nil, waiting != nil, sung, viewY(time()), shown(time()), art.sublayers?.count ?? 0, link?.isPaused ?? true && timer == nil)
    }
}
