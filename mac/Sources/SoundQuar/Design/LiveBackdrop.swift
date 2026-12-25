import Combine
import AppKit
import QuartzCore
import SwiftUI

/// The moving background, built from Core Animation layers. All motion is set up once as layer
/// animations that the system runs on the GPU, so the app itself does almost no work per frame.
/// Only the music glow is touched from code (about 10 times a second, while playing).
struct LiveBackdrop: NSViewRepresentable {
    var preset: DesignPreset
    var calm: Bool
    var running: Bool
    var tint: Color?
    var clock: PulseClock?

    func makeNSView(context: Context) -> LiveBackdropView { LiveBackdropView() }

    func updateNSView(_ v: LiveBackdropView, context: Context) {
        v.configure(preset: preset, calm: calm)
        v.setRunning(running)
        v.setTint(tint.map { NSColor($0) })
        v.follow(clock)
    }
}

final class LiveBackdropView: NSView {
    override var isFlipped: Bool { true }
    private var pulseSub: AnyCancellable?
    private weak var pulseClock: PulseClock?
    /// Follows the music level itself (no SwiftUI update 10 times a second).
    func follow(_ c: PulseClock?) {
        guard c !== pulseClock else { return }
        pulseClock = c
        pulseSub = c?.$level.sink { [weak self] in self?.setPulse($0) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var preset: DesignPreset?
    private var calm = false
    private var builtSize: CGSize = .zero
    private var running = true
    private var tint: NSColor?
    private let root = CALayer()
    private var tintGlow: CAGradientLayer?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(root)
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(preset: DesignPreset, calm: Bool) {
        guard preset != self.preset || calm != self.calm else { return }
        self.preset = preset; self.calm = calm
        rebuild()
    }

    override func layout() {
        super.layout()
        // Rebuild when the size really changes (not on every pixel of a live resize).
        if abs(bounds.width - builtSize.width) > 40 || abs(bounds.height - builtSize.height) > 40 { rebuild() }
        root.frame = bounds
    }

    func setRunning(_ on: Bool) {
        guard on != running else { return }
        running = on
        if on {                                   // resume where it stopped
            let paused = root.timeOffset
            root.speed = 1; root.timeOffset = 0; root.beginTime = 0
            root.beginTime = root.convertTime(CACurrentMediaTime(), from: nil) - paused
        } else {                                  // freeze the current frame
            let t = root.convertTime(CACurrentMediaTime(), from: nil)
            root.speed = 0; root.timeOffset = t
        }
    }

    func setTint(_ c: NSColor?) {
        guard c != tint else { return }
        tint = c
        guard preset == .classic else { return }              // gothic stays white, creepy cute stays pink
        guard let g = tintGlow, let base = c ?? fallbackTint else { return }
        CATransaction.begin(); CATransaction.setAnimationDuration(max(1.4, TrackFlow.current?.left ?? 0))     // as long as the tracks are mixed
        g.colors = Self.radial(base, tintAlpha)
        CATransaction.commit()
    }

    func setPulse(_ level: Double) {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.12)
        tintGlow?.opacity = Float(0.55 + 0.45 * level)
        // Gothic: a white flash runs over the corner thorns on loud parts of the track.
        let flash = Float(max(0, (level - 0.55) / 0.45))
        for f in flashLayers { f.opacity = flash }
        CATransaction.commit()
    }

    private var tintAlpha: CGFloat = 0.2
    private var flashLayers: [CALayer] = []

    private var fallbackTint: NSColor? {
        switch preset {
        case .gothic: return NSColor(hex: 0xa3122a)
        case .cute: return NSColor(hex: 0xff8fc7)
        case .y2k: return NSColor(hex: 0x8ec5ff)
        case .glitch: return NSColor(hex: 0xb026ff)
        case .classic: return NSColor(hex: 0xb44cf0)
        case .ribs, .black, .white, .gray: return nil
        case nil: return nil
        }
    }

    // MARK: Building

    private func rebuild() {
        root.sublayers?.forEach { $0.removeFromSuperlayer() }
        tintGlow = nil
        flashLayers = []
        builtSize = bounds.size
        guard let preset, bounds.width > 10, bounds.height > 10 else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        switch preset {
        case .gothic: buildGothic()
        case .cute: buildCute()
        case .y2k: buildY2K()
        case .glitch: buildGlitch()
        case .classic: buildClassic()
        case .ribs: break                                     // an even light table, nothing moves behind the page
        case .black, .white, .gray: break                     // one flat colour
        }
        CATransaction.commit()
    }

    private var w: CGFloat { bounds.width }
    private var h: CGFloat { bounds.height }
    private func r(_ i: Int, _ k: Int) -> CGFloat { CGFloat(Backdrop.rnd(i, k)) }
    private var slow: Double { calm ? 1.7 : 1 }

    private static func radial(_ c: NSColor, _ a: CGFloat) -> [CGColor] {
        [c.withAlphaComponent(a).cgColor, c.withAlphaComponent(a * 0.35).cgColor, c.withAlphaComponent(0).cgColor]
    }

    private func glowLayer(center: CGPoint, radius: CGFloat, color: NSColor, alpha: CGFloat) -> CAGradientLayer {
        let g = CAGradientLayer()
        g.type = .radial
        g.colors = Self.radial(color, alpha)
        g.locations = [0, 0.45, 1]
        g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
        g.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        g.position = center
        return g
    }

    private func repeatAnim(_ key: String, from: Any, to: Any, duration: Double, autoreverse: Bool = true,
                            phase: Double = 0, ease: CAMediaTimingFunctionName = .easeInEaseOut) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from; a.toValue = to
        a.duration = duration; a.autoreverses = autoreverse; a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: ease)
        a.timeOffset = phase * duration        // start part-way, so layers do not move in step
        a.isRemovedOnCompletion = false
        return a
    }

    /// A layer that moves through `values` once per `cycle` seconds, during the first `active` seconds.
    private func occasional(_ key: String, values: [Any], active: Double, cycle: Double, first: Double) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values + [values.last!]
        let n = values.count
        a.keyTimes = (0..<n).map { NSNumber(value: active / cycle * Double($0) / Double(n - 1)) } + [1]
        a.duration = cycle; a.repeatCount = .infinity
        a.beginTime = CACurrentMediaTime() + first
        a.fillMode = .both
        a.isRemovedOnCompletion = false
        return a
    }

    /// A circle image for particles: a soft dot, or a filled shape path.
    private func shapeLayer(_ path: CGPath, fill: NSColor) -> CAShapeLayer {
        let s = CAShapeLayer(); s.path = path; s.fillColor = fill.cgColor; return s
    }

    /// Particles that drift endlessly in one direction. Each is drawn twice, one screen apart, inside
    /// a field twice the screen tall; the field slides by one screen and starts over, so the loop is seamless.
    private func particleField(count: Int, seed: Int, down: Bool, duration: Double,
                               make: (Int) -> CALayer) -> CALayer {
        let field = CALayer()
        field.frame = CGRect(x: 0, y: down ? -h : 0, width: w, height: h * 2)
        for i in 0..<count {
            for copy in 0..<2 {
                let p = make(i)
                p.position = CGPoint(x: r(seed + i, 1) * w, y: r(seed + i, 2) * h + CGFloat(copy) * h)
                field.addSublayer(p)
            }
        }
        let a = CABasicAnimation(keyPath: "position.y")
        let y0 = field.position.y
        a.fromValue = y0; a.toValue = down ? y0 + h : y0 - h
        a.duration = duration; a.repeatCount = .infinity; a.isRemovedOnCompletion = false
        field.add(a, forKey: "flow")
        return field
    }

    // MARK: Готика (black and white: xerox grain, halftone, thorns, ASCII, copier glitch)

    private func buildGothic() {
        let grey = NSColor(white: 0.8, alpha: 1)

        // A faint white glow from above that breathes with the music.
        let tg = glowLayer(center: CGPoint(x: w * 0.5, y: -h * 0.1), radius: max(w, h) * 0.5, color: .white, alpha: 0.07)
        tg.opacity = 0.7
        root.addSublayer(tg); tintGlow = tg

        // Drifting ASCII symbols, like the starfield of an old cracktro.
        let glyphs = ["+", "†", "✠", "·", "+", "×", "·"]
        for band in 0..<2 {
            let field = particleField(count: calm ? 6 : 13, seed: 500 + band * 40, down: true,
                                      duration: Double(h) / (5 + 7 * Double(band)) * slow) { i in
                let t = CATextLayer()
                t.string = glyphs[(i + band * 3) % glyphs.count]
                let size = 10 + 7 * self.r(500 + band * 40 + i, 3)
                t.font = NSFont(name: "Menlo", size: size); t.fontSize = size
                t.foregroundColor = grey.withAlphaComponent(0.22 + 0.2 * self.r(i, 4)).cgColor
                t.alignmentMode = .center
                t.contentsScale = 2
                t.bounds = CGRect(x: 0, y: 0, width: size * 1.4, height: size * 1.5)
                t.add(self.repeatAnim("opacity", from: 0.35, to: 1, duration: 2 + 3 * Double(self.r(i, 5)), phase: Double(self.r(i, 6))), forKey: "twinkle")
                return t
            }
            root.addSublayer(field)
        }

        // Thorns growing out of the four corners: drawn as a line first, then filled; a white copy flashes on loud parts.
        let size = min(260, min(w, h) * 0.32)
        let corners: [(CGFloat, CGFloat, CGPoint)] = [(1, 1, .zero), (-1, 1, CGPoint(x: w, y: 0)), (1, -1, CGPoint(x: 0, y: h)), (-1, -1, CGPoint(x: w, y: h))]
        for (k, (sx, sy, origin)) in corners.enumerated() {
            var tr = CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: sx, y: sy)
            guard let path = CornerThorns().path(in: CGRect(x: 0, y: 0, width: size, height: size)).cgPath.copy(using: &tr) else { continue }
            let outline = CAShapeLayer()
            outline.path = path; outline.fillColor = nil
            outline.strokeColor = NSColor(white: 0.85, alpha: 0.6).cgColor; outline.lineWidth = 0.8
            let grow = CABasicAnimation(keyPath: "strokeEnd")
            grow.fromValue = 0; grow.toValue = 1; grow.duration = 1.8; grow.beginTime = CACurrentMediaTime() + 0.15 * Double(k)
            grow.fillMode = .backwards; grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
            outline.add(grow, forKey: "grow")
            let fill = CAShapeLayer()
            fill.path = path; fill.fillColor = NSColor(white: 0.16, alpha: 1).cgColor
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0; appear.toValue = 1; appear.duration = 1.2; appear.beginTime = CACurrentMediaTime() + 1.2 + 0.15 * Double(k)
            appear.fillMode = .backwards
            fill.add(appear, forKey: "appear")
            let flash = CAShapeLayer()
            flash.path = path; flash.fillColor = NSColor.white.withAlphaComponent(0.85).cgColor
            flash.shadowColor = NSColor.white.cgColor; flash.shadowRadius = 8; flash.shadowOpacity = 0.9; flash.shadowOffset = .zero
            flash.opacity = 0
            flashLayers.append(flash)
            root.addSublayer(fill); root.addSublayer(outline); root.addSublayer(flash)
        }

        // Halftone dots towards the edges (drawn once).
        let half = CALayer(); half.frame = bounds
        half.contents = GrainTexture.halftone(size: bounds.size)
        half.contentsGravity = .resize
        root.addSublayer(half)

        // Xerox grain over everything. Still: the user asked to remove its grey flicker (2026-11-27).
        let grain = CALayer(); grain.frame = bounds
        let frames = GrainTexture.frames(size: CGSize(width: w / 2, height: h / 2), count: 1)
        grain.contents = frames.first
        grain.contentsGravity = .resize
        grain.magnificationFilter = .nearest
        grain.opacity = calm ? 0.10 : 0.14
        root.addSublayer(grain)

        // A copier glitch now and then: a bright band of noise and a black band jump across for a moment.
        if !calm, let noise = frames.last {
            for (j, white) in [true, false].enumerated() {
                let band = CALayer()
                band.bounds = CGRect(x: 0, y: 0, width: w, height: white ? 10 : 26)
                band.position = CGPoint(x: w / 2, y: -100)
                if white { band.contents = noise; band.contentsGravity = .resize; band.opacity = 0.0 }
                else { band.backgroundColor = NSColor.black.cgColor }
                let ys = [h * 0.32, h * 0.36, h * 0.7, h * 0.33].map { NSValue(point: CGPoint(x: w / 2 + (white ? 14 : -10), y: $0 + CGFloat(j) * 6)) }
                band.add(occasional("position", values: [NSValue(point: CGPoint(x: w / 2, y: -100))] + ys + [NSValue(point: CGPoint(x: w / 2, y: -100))],
                                    active: 0.35, cycle: 25, first: 9), forKey: "jump")
                if white { band.add(occasional("opacity", values: [0, 0.9, 0.5, 1, 0.7, 0], active: 0.35, cycle: 25, first: 9), forKey: "blink") }
                root.addSublayer(band)
            }
        }

        // Vignette.
        let vig = CAGradientLayer()
        vig.type = .radial; vig.frame = bounds
        vig.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.7).cgColor]
        vig.locations = [0, 0.6, 1]
        vig.startPoint = CGPoint(x: 0.5, y: 0.45); vig.endPoint = CGPoint(x: 1.15, y: 1.15)
        root.addSublayer(vig)
    }

    // MARK: Creepy cute (light: pink dot screen, pixel hearts and emoticons, a flying eye-heart, a little blood)

    private func spriteLayer(_ sprite: Sprite, pixel: CGFloat) -> CALayer {
        let l = CALayer()
        l.contents = PixelArt.image(sprite, scale: 2)
        l.magnificationFilter = .nearest
        l.bounds = CGRect(x: 0, y: 0, width: CGFloat(sprite.width) * pixel, height: CGFloat(sprite.height) * pixel)
        return l
    }

    private func buildCute() {
        let pink = NSColor(hex: 0xff4f9a), ink = NSColor(hex: 0x1c1418)

        // Pink glow from the top-left that breathes with the music.
        let tg = glowLayer(center: CGPoint(x: w * 0.15, y: -h * 0.05), radius: max(w, h) * 0.55, color: pink, alpha: 0.16)
        tg.opacity = 0.7
        root.addSublayer(tg); tintGlow = tg

        // Dot screen.
        let dots = CALayer(); dots.frame = bounds
        dots.contents = DotTexture.image(size: bounds.size, color: pink.withAlphaComponent(0.11), step: 7)
        dots.contentsGravity = .resize
        root.addSublayer(dots)

        // Pixel hearts and emoticons floating up, fading near the top.
        let rise = CALayer(); rise.frame = bounds
        let fade = CAGradientLayer(); fade.frame = bounds
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor]; fade.startPoint = CGPoint(x: 0.5, y: 0); fade.endPoint = CGPoint(x: 0.5, y: 0.7)
        rise.mask = fade
        let faces = ["x_x", ">_<", "XD", "rawr", "<3", ":3", "T_T"]
        for band in 0..<2 {
            let field = particleField(count: calm ? 4 : 9, seed: 700 + band * 50, down: false,
                                      duration: Double(h) / (12 + 10 * Double(band)) * slow) { i in
                let layer: CALayer
                if (i + band) % 3 == 0 {
                    let t = CATextLayer()
                    t.string = faces[(i + band) % faces.count]
                    t.font = NSFont(name: "Pixelify Sans", size: 14); t.fontSize = 13 + 5 * self.r(i, 20)
                    t.foregroundColor = (i % 2 == 0 ? pink : ink).withAlphaComponent(0.35).cgColor
                    t.alignmentMode = .center; t.contentsScale = 2
                    t.bounds = CGRect(x: 0, y: 0, width: 54, height: 22)
                    layer = t
                } else {
                    layer = self.spriteLayer(i % 4 == 1 ? .stitchedHeart : .heart, pixel: 2 + CGFloat(i % 3))
                    layer.opacity = 0.75
                }
                let sway = self.repeatAnim("position.x", from: -8, to: 8, duration: 2.2 + Double(self.r(i, 14)) * 2, phase: Double(self.r(i, 15)))
                sway.isAdditive = true
                layer.add(sway, forKey: "sway")
                return layer
            }
            rise.addSublayer(field)
        }
        root.addSublayer(rise)

        if !calm {
            // A winged eye-heart flying across now and then; its eye blinks.
            let px: CGFloat = 4
            let heart = spriteLayer(.eyeHeart, pixel: px)
            let lid = CALayer()
            lid.frame = CGRect(x: 9 * px, y: 4 * px, width: 7 * px, height: 2 * px)
            lid.backgroundColor = pink.cgColor; lid.opacity = 0
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [0, 0, 1, 0]; blink.keyTimes = [0, 0.9, 0.95, 1]; blink.duration = 2.6; blink.repeatCount = .infinity
            lid.add(blink, forKey: "blink")
            heart.addSublayer(lid)
            heart.add(repeatAnim("transform.scale.y", from: 1, to: 0.88, duration: 0.22), forKey: "flap")
            heart.position = CGPoint(x: -200, y: -200)
            let path = [CGPoint(x: -w * 0.1, y: h * 0.3), CGPoint(x: w * 0.25, y: h * 0.22), CGPoint(x: w * 0.5, y: h * 0.3),
                        CGPoint(x: w * 0.75, y: h * 0.2), CGPoint(x: w * 1.12, y: h * 0.26)]
            heart.add(occasional("position", values: path.map { NSValue(point: $0) }, active: 10, cycle: 40, first: 6), forKey: "fly")
            root.addSublayer(heart)

            // A little blood: now and then a drop runs down from the top edge, then falls.
            for k in 0..<2 {
                let x = w * (0.3 + 0.4 * CGFloat(k)) + 30 * r(k, 30)
                let trail = CALayer()
                trail.backgroundColor = NSColor(hex: 0xc4002f).cgColor
                trail.anchorPoint = CGPoint(x: 0.5, y: 0)
                trail.bounds = CGRect(x: 0, y: 0, width: 4, height: 0)
                trail.position = CGPoint(x: x, y: 0)
                let cycle = 34.0 + 9 * Double(k), first = 14.0 + 11 * Double(k)
                trail.add(occasional("bounds.size.height", values: [0, 18, 36, 48, 48, 48], active: 9, cycle: cycle, first: first), forKey: "run")
                trail.add(occasional("opacity", values: [1, 1, 1, 1, 0.6, 0], active: 9, cycle: cycle, first: first), forKey: "dry")
                root.addSublayer(trail)
                let drop = spriteLayer(.drop, pixel: 3)
                drop.position = CGPoint(x: x, y: -40)
                drop.add(occasional("position", values: [CGPoint(x: x, y: 0), CGPoint(x: x, y: 18), CGPoint(x: x, y: 36), CGPoint(x: x, y: 50),
                                                         CGPoint(x: x, y: h * 0.35), CGPoint(x: x, y: h * 0.7)].map { NSValue(point: $0) },
                                     active: 9, cycle: cycle, first: first), forKey: "fall")
                drop.add(occasional("opacity", values: [1, 1, 1, 1, 0.7, 0], active: 9, cycle: cycle, first: first), forKey: "fade")
                root.addSublayer(drop)
            }

            // A rare pixel glitch: a few blocks jump for a moment.
            let glitch = CALayer(); glitch.frame = bounds; glitch.opacity = 0
            for b in 0..<4 {
                let block = CALayer()
                block.frame = CGRect(x: r(b, 40) * w, y: h * (0.3 + 0.4 * r(b, 41)), width: 40 + 120 * r(b, 42), height: 6 + 10 * r(b, 43))
                block.backgroundColor = (b % 2 == 0 ? pink : ink).withAlphaComponent(0.5).cgColor
                glitch.addSublayer(block)
            }
            glitch.add(occasional("opacity", values: [0, 1, 0, 1, 0], active: 0.3, cycle: 23, first: 17), forKey: "blink")
            glitch.add(occasional("position.x", values: [w / 2, w / 2 + 12, w / 2 - 8, w / 2], active: 0.3, cycle: 23, first: 17), forKey: "jump")
            root.addSublayer(glitch)
        }
    }

    // MARK: Y2K (light sky, drifting clouds, floating chrome drops, sparkles, a butterfly, sun glare)

    private func image<V: View>(_ v: V, size: CGSize) -> CGImage? {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        return r.cgImage
    }

    private func sparkleLayer(size: CGFloat, color: NSColor) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.bounds = CGRect(x: 0, y: 0, width: size, height: size * 1.2)
        l.path = Sparkle().path(in: l.bounds).cgPath
        l.fillColor = color.cgColor
        return l
    }

    private func buildY2K() {
        let navy = NSColor(hex: 0x0b3a9e), pink = NSColor(hex: 0xff8ad8), lavender = NSColor(hex: 0xc9b8ff)

        // Sun glare in the top-right corner; it breathes with the music.
        let sun = glowLayer(center: CGPoint(x: w * 0.86, y: h * 0.04), radius: max(w, h) * 0.42, color: .white, alpha: 0.95)
        sun.opacity = 0.8
        root.addSublayer(sun); tintGlow = sun
        let haze = glowLayer(center: CGPoint(x: w * 0.1, y: h * 1.0), radius: max(w, h) * 0.5, color: lavender, alpha: 0.28)
        root.addSublayer(haze)

        // Soft clouds drifting sideways.
        for i in 0..<(calm ? 3 : 5) {
            let cloud = CALayer()
            let cw = w * (0.28 + 0.2 * r(900 + i, 1)), ch = cw * 0.32
            let pad = ch * 1.1                       // room for the puffs' soft edges (the bitmap clips to bounds)
            cloud.bounds = CGRect(x: 0, y: 0, width: cw + pad * 2, height: ch + pad * 2)
            cloud.position = CGPoint(x: r(900 + i, 2) * w, y: h * (0.06 + 0.5 * r(900 + i, 3)))
            for k in 0..<4 {           // a few overlapping puffs
                let puff = glowLayer(center: CGPoint(x: pad + cw * (0.2 + 0.2 * CGFloat(k)), y: pad + ch * (0.5 + 0.12 * CGFloat(k % 2))),
                                     radius: ch * (0.7 + 0.25 * r(i * 7 + k, 4)), color: .white, alpha: 0.75)
                cloud.addSublayer(puff)
            }
            // drawn once into a bitmap: moving it then costs one textured quad, not four big gradients
            cloud.shouldRasterize = true
            cloud.rasterizationScale = 1               // soft and blurry anyway
            let drift = repeatAnim("position.x", from: cloud.position.x - w * 0.12, to: cloud.position.x + w * 0.12,
                                   duration: (60 + 40 * Double(r(i, 5))) * slow, phase: Double(r(i, 6)))
            cloud.add(drift, forKey: "drift")
            root.addSublayer(cloud)
        }

        // Floating chrome drops, bobbing and tilting.
        let blob = image(ChromeBlob(tilt: 0), size: CGSize(width: 120, height: 64))
        for i in 0..<(calm ? 3 : 6) {
            let l = CALayer()
            let bw = 50 + 80 * r(950 + i, 1)
            l.bounds = CGRect(x: 0, y: 0, width: bw, height: bw * 0.53)
            l.contents = blob
            l.position = CGPoint(x: w * (0.08 + 0.84 * r(950 + i, 2)), y: h * (0.12 + 0.75 * r(950 + i, 3)))
            l.opacity = 0.55 + 0.3 * Float(r(950 + i, 4))
            l.transform = CATransform3DMakeRotation(CGFloat(-0.25 + 0.5 * r(950 + i, 5)), 0, 0, 1)
            let bob = repeatAnim("position.y", from: -10, to: 10, duration: (5 + 4 * Double(r(i, 6))) * slow, phase: Double(r(i, 7)))
            bob.isAdditive = true
            l.add(bob, forKey: "bob")
            let tilt = repeatAnim("transform.rotation.z", from: -0.06, to: 0.06, duration: (7 + 5 * Double(r(i, 8))) * slow, phase: Double(r(i, 9)))
            tilt.isAdditive = true
            l.add(tilt, forKey: "tilt")
            root.addSublayer(l)
        }

        // Twinkling sparkles.
        for i in 0..<(calm ? 10 : 22) {
            let sz = 8 + 16 * r(1000 + i, 1)
            let sp = sparkleLayer(size: sz, color: [navy, .white, pink, navy][i % 4].withAlphaComponent(0.85))
            sp.position = CGPoint(x: r(1000 + i, 2) * w, y: r(1000 + i, 3) * h)
            sp.add(repeatAnim("opacity", from: 0.1, to: 1, duration: 1.4 + 2.2 * Double(r(i, 4)), phase: Double(r(i, 5))), forKey: "twinkle")
            sp.add(repeatAnim("transform.scale", from: 0.6, to: 1.1, duration: 1.4 + 2.2 * Double(r(i, 4)), phase: Double(r(i, 5))), forKey: "pulse")
            root.addSublayer(sp)
        }

        if !calm {
            // A butterfly flutters across now and then.
            let bf = CAShapeLayer()
            bf.bounds = CGRect(x: 0, y: 0, width: 34, height: 30)
            bf.path = Butterfly().path(in: bf.bounds).cgPath
            bf.fillColor = lavender.cgColor; bf.strokeColor = navy.cgColor; bf.lineWidth = 1.2
            bf.position = CGPoint(x: -100, y: -100)
            bf.add(repeatAnim("transform.scale.x", from: 1, to: 0.35, duration: 0.18), forKey: "flap")
            let path = [CGPoint(x: -w * 0.05, y: h * 0.62), CGPoint(x: w * 0.2, y: h * 0.45), CGPoint(x: w * 0.42, y: h * 0.55),
                        CGPoint(x: w * 0.66, y: h * 0.32), CGPoint(x: w * 1.08, y: h * 0.4)]
            bf.add(occasional("position", values: path.map { NSValue(point: $0) }, active: 12, cycle: 40, first: 8), forKey: "fly")
            root.addSublayer(bf)
        }

        // Faint digital-camera grain.
        let grain = CALayer(); grain.frame = bounds
        grain.contents = GrainTexture.frames(size: CGSize(width: w / 2, height: h / 2), count: 1).first
        grain.contentsGravity = .resize; grain.magnificationFilter = .nearest
        grain.opacity = 0.06
        root.addSublayer(grain)
    }

    // MARK: Glitchcore (dark: violet fog, acid tribal corners, halftone, glitch streaks, a stray error window)

    private func buildGlitch() {
        let green = NSColor(hex: 0x39ff6a), violet = NSColor(hex: 0xb026ff)

        let fog = glowLayer(center: CGPoint(x: w * 0.5, y: h * 1.05), radius: max(w, h) * 0.6, color: violet, alpha: 0.42)
        fog.opacity = 0.7
        root.addSublayer(fog); tintGlow = fog
        let acid = glowLayer(center: CGPoint(x: w * 0.05, y: h * 0.05), radius: max(w, h) * 0.35, color: green, alpha: 0.1)
        acid.add(repeatAnim("opacity", from: 0.6, to: 1, duration: 6 * slow), forKey: "breathe")
        root.addSublayer(acid)

        // Tribal hooks in the four corners: dark fill, green outline; a green glow lights them on loud parts.
        let size = min(240, min(w, h) * 0.3)
        let corners: [(CGFloat, CGFloat, CGPoint)] = [(1, 1, .zero), (-1, 1, CGPoint(x: w, y: 0)), (1, -1, CGPoint(x: 0, y: h)), (-1, -1, CGPoint(x: w, y: h))]
        for (sx, sy, origin) in corners {
            var tr = CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: sx, y: sy)
            guard let path = TribalCorner().path(in: CGRect(x: 0, y: 0, width: size, height: size)).cgPath.copy(using: &tr) else { continue }
            let fill = CAShapeLayer(); fill.path = path
            fill.fillColor = NSColor(hex: 0x12061a).cgColor
            fill.strokeColor = green.withAlphaComponent(0.7).cgColor; fill.lineWidth = 1.2
            let flash = CAShapeLayer(); flash.path = path
            flash.fillColor = green.withAlphaComponent(0.75).cgColor
            flash.shadowColor = green.cgColor; flash.shadowRadius = 10; flash.shadowOpacity = 1; flash.shadowOffset = .zero
            flash.shadowPath = path               // a given shape: no offscreen pass to find it every frame
            flash.opacity = 0
            flashLayers.append(flash)
            root.addSublayer(fill); root.addSublayer(flash)
        }

        // Halftone towards the edges.
        let half = CALayer(); half.frame = bounds
        half.contents = GrainTexture.halftone(size: bounds.size)
        half.contentsGravity = .resize; half.opacity = 0.8
        root.addSublayer(half)

        if !calm {
            // Glitch streaks: green and violet bands jump across for a moment, every ~20 s.
            for k in 0..<5 {
                let band = CALayer()
                band.bounds = CGRect(x: 0, y: 0, width: w * (0.4 + 0.6 * r(1100 + k, 1)), height: 3 + 14 * r(1100 + k, 2))
                band.backgroundColor = (k % 2 == 0 ? green : violet).withAlphaComponent(0.55).cgColor
                band.position = CGPoint(x: w / 2, y: -100)
                let y0 = h * (0.2 + 0.6 * r(1100 + k, 3))
                let xs: [CGFloat] = [w * 0.4, w * 0.62, w * 0.5, w * 0.55]
                let pts = [CGPoint(x: w / 2, y: -100)] + xs.enumerated().map { CGPoint(x: $0.element, y: y0 + CGFloat($0.offset) * 4) } + [CGPoint(x: w / 2, y: -100)]
                band.add(occasional("position", values: pts.map { NSValue(point: $0) }, active: 0.4, cycle: 20, first: 6 + 0.04 * Double(k)), forKey: "jump")
                root.addSublayer(band)
            }

            // A stray "error" window flickers on for a second now and then (empty: no real message).
            let win = CALayer()
            win.bounds = CGRect(x: 0, y: 0, width: 220, height: 96)
            win.backgroundColor = NSColor(hex: 0x0a0410).withAlphaComponent(0.9).cgColor
            win.borderColor = green.cgColor; win.borderWidth = 1
            win.shadowColor = violet.cgColor; win.shadowRadius = 14; win.shadowOpacity = 0.9; win.shadowOffset = .zero
            win.shadowPath = CGPath(rect: win.bounds, transform: nil)
            let bar = CALayer(); bar.frame = CGRect(x: 0, y: 0, width: 220, height: 18); bar.backgroundColor = green.cgColor
            win.addSublayer(bar)
            let title = CATextLayer(); title.string = "error.exe"; title.font = NSFont(name: "Andale Mono", size: 11); title.fontSize = 11
            title.foregroundColor = NSColor.black.cgColor; title.contentsScale = 2; title.frame = CGRect(x: 6, y: 2, width: 150, height: 16)
            win.addSublayer(title)
            let msg = CATextLayer(); msg.string = "!! signal lost"; msg.font = NSFont(name: "Andale Mono", size: 12); msg.fontSize = 12
            msg.foregroundColor = green.cgColor; msg.contentsScale = 2; msg.frame = CGRect(x: 12, y: 40, width: 200, height: 20)
            win.addSublayer(msg)
            win.position = CGPoint(x: w * 0.7, y: h * 0.3)
            win.opacity = 0
            win.add(occasional("opacity", values: [0, 1, 0.2, 1, 1, 1, 0.3, 0], active: 1.3, cycle: 47, first: 21), forKey: "flicker")
            win.add(occasional("position.x", values: [w * 0.7, w * 0.7 + 8, w * 0.7, w * 0.7, w * 0.7 - 6, w * 0.7], active: 1.3, cycle: 47, first: 21), forKey: "shake")
            root.addSublayer(win)
        }

        // Vignette.
        let vig = CAGradientLayer()
        vig.type = .radial; vig.frame = bounds
        vig.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.6).cgColor]
        vig.locations = [0, 0.6, 1]
        vig.startPoint = CGPoint(x: 0.5, y: 0.45); vig.endPoint = CGPoint(x: 1.15, y: 1.15)
        root.addSublayer(vig)
    }

    // MARK: Классика

    private func buildClassic() {
        let colors: [NSColor?] = [nil, NSColor(hex: 0x6d28d9), NSColor(hex: 0xdb2777)]
        for i in 0..<3 {
            let g = glowLayer(center: CGPoint(x: w * (0.2 + 0.3 * CGFloat(i)), y: h * (0.25 + 0.2 * CGFloat(i % 2))),
                              radius: max(w, h) * 0.35, color: colors[i] ?? (tint ?? fallbackTint!), alpha: 0.14)
            tintAlpha = 0.14
            if i == 0 { tintGlow = g }
            g.add(repeatAnim("position.x", from: g.position.x - w * 0.08, to: g.position.x + w * 0.08,
                             duration: 40 * slow, phase: Double(i) / 3), forKey: "drift")
            root.addSublayer(g)
        }
    }
}

/// Pre-drawn textures for the gothic preset: photocopy noise and halftone dots.
enum GrainTexture {
    private static var frameCache: [String: [CGImage]] = [:]

    /// `count` frames of sparse grey speckle noise (white and black specks on transparent).
    static func frames(size: CGSize, count: Int) -> [CGImage] {
        let w = max(8, Int(size.width)), h = max(8, Int(size.height))
        let key = "\(w)x\(h)x\(count)"
        if let c = frameCache[key] { return c }
        var out: [CGImage] = []
        for f in 0..<count {
            var rng = SeededRandom(seed: UInt64(0x5eed + f * 7919))
            var px = [UInt8](repeating: 0, count: w * h * 2)      // grey + alpha
            for i in 0..<(w * h) {
                let v = rng.next()
                let roll = v % 100
                if roll < 9 { px[i * 2] = 255; px[i * 2 + 1] = UInt8(60 + (v >> 8) % 140) }        // white speck
                else if roll < 14 { px[i * 2] = 0; px[i * 2 + 1] = UInt8(80 + (v >> 8) % 120) }    // black speck
            }
            let data = Data(px)
            guard let provider = CGDataProvider(data: data as CFData),
                  let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 16, bytesPerRow: w * 2,
                                    space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else { continue }
            out.append(img)
        }
        frameCache[key] = out
        return out
    }

    /// Grey halftone dots that grow towards the edges of the window.
    static func halftone(size: CGSize) -> CGImage? {
        let w = max(8, Int(size.width)), h = max(8, Int(size.height))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(NSColor(white: 1, alpha: 0.09).cgColor)
        let step: CGFloat = 8
        let cx = CGFloat(w) / 2, cy = CGFloat(h) / 2
        var y: CGFloat = 0
        var row = 0
        while y < CGFloat(h) {
            var x: CGFloat = row % 2 == 0 ? 0 : step / 2
            while x < CGFloat(w) {
                let dx = (x - cx) / cx, dy = (y - cy) / cy
                let d = sqrt(dx * dx + dy * dy)
                let rad = max(0, (d - 0.72) / 0.5) * step * 0.42
                if rad > 0.3 { ctx.fillEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)) }
                x += step
            }
            y += step; row += 1
        }
        return ctx.makeImage()
    }
}

/// A dot screen image (creepy cute background).
enum DotTexture {
    static func image(size: CGSize, color: NSColor, step: CGFloat) -> CGImage? {
        let w = max(8, Int(size.width)), h = max(8, Int(size.height))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(color.cgColor)
        var y: CGFloat = step / 2, row = 0
        while y < CGFloat(h) {
            var x: CGFloat = row % 2 == 0 ? step / 2 : step
            while x < CGFloat(w) { ctx.fillEllipse(in: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)); x += step }
            y += step; row += 1
        }
        return ctx.makeImage()
    }
}
