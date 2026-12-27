import AppKit
import CoreText

// The big "Сейчас играет" screen (0.15.0, the plain themes): the cover fills the corner of the window, its right edge is cut by the
// sound. Sound and words are one tape that moves up past a needle; every line lies exactly at its second. This file is only
// geometry, time and colour, without a view.

/// Where everything stands in a window of this size.
struct TapeLayout: Equatable {
    let size: CGSize
    let narrow: Bool
    /// Side of the cover in the top left corner.
    let cover: CGFloat
    /// The height at which the sound of this very moment is.
    let needle: CGFloat
    /// Size of the letters of the words.
    let font: CGFloat

    init(_ s: CGSize) {
        size = s
        narrow = s.width < 1000
        cover = max(120, min(s.width * 0.5, s.height - 190)).rounded()
        needle = (cover * 0.56).rounded()
        font = min(31, max(21, s.width * 0.0212)).rounded()
    }
    var textX: CGFloat { cover + (narrow ? 104 : 112) }
    var textWidth: CGFloat { max(120, size.width - textX - (narrow ? 44 : 64)) }
    var waveWidth: CGFloat { max(1, size.width - cover) }
    /// How far the loudest sound reaches from the cover: beside words, and where nobody sings.
    static let thin: CGFloat = 84
    var wide: CGFloat { waveWidth * 0.76 }
    static let fadeTop: CGFloat = 90, fadeBottom: CGFloat = 120
    static let step: CGFloat = 6, thick: CGFloat = 4
}

/// The second of the track that sounds now. The player tells it twice a second; between two reports the tape goes on by itself, and
/// a report that is a little off is taken in slowly, so nothing trembles.
struct TapeClock {
    /// More than this is a jump (a seek), not a late report.
    static let jump = 0.25
    /// Without news for so long the sound hangs, and the tape stops.
    static let patience = 0.9
    /// Right after a seek or a new track it may still be loading: only so far ahead until the first news.
    static let start = 0.35
    private(set) var playing = false
    private var position = 0.0, at = 0.0, lag = 0.0, fresh = true
    private var held: (t: Double, until: Double)?

    func value(_ now: Double) -> Double {
        if let held, now < held.until { return held.t }
        let d = max(0, now - at)
        return position + (playing ? min(d, fresh ? Self.start : Self.patience) : 0) - lag * exp(-d / 0.35)
    }
    /// true: it was a jump.
    @discardableResult
    mutating func report(_ p: Double, playing now_: Bool, _ now: Double) -> Bool {
        if let h = held {
            if now < h.until, abs(p - h.t) > 1.2 { playing = now_; return false }        // a report from before the seek
            held = nil
            (position, at, playing, lag, fresh) = (p, now, now_, 0, true)
            return abs(p - h.t) > Self.jump
        }
        let off = p - value(now), jumped = abs(off) > Self.jump
        (position, at, playing, lag, fresh) = (p, now, now_, jumped ? 0 : off, jumped)
        return jumped
    }
    /// The user chose this second: shown at once, the player follows.
    mutating func hold(_ t: Double, _ now: Double) { held = (t, now + 1.5) }
    mutating func restart(_ p: Double, playing: Bool, _ now: Double) { (position, at, self.playing, lag, held, fresh) = (p, now, playing, 0, nil, true) }
}

/// Seconds and places on the tape. Straight between two lines; where the lines come faster than they are tall, the tape is stretched
/// there, so that they never lie on each other and still every one is at its second.
struct TapeMap: Equatable {
    private(set) var t: [Double] = [0], y: [Double] = [0]
    /// Points a second before, after and where nothing else is asked for.
    private(set) var pace = TapeMap.plainPace
    static let plainPace = 30.0

    static let plain = TapeMap()

    init() {}
    /// `rows`: the second and the height of every line, in order.
    init(rows: [(t: Double, height: Double)], air: Double = 10) {
        var need: [Double] = []
        for (a, b) in zip(rows, rows.dropFirst()) where b.t > a.t { need.append((a.height + air) / (b.t - a.t)) }
        need.sort()
        pace = min(56, max(24, need.isEmpty ? 24 : need[min(need.count - 1, Int(Double(need.count) * 0.85))]))
        for (i, r) in rows.enumerated() where r.t > t.last! + 1e-6 {
            let straight = (r.t - t.last!) * pace
            t.append(r.t); y.append(y.last! + (i > 0 ? max(straight, rows[i - 1].height + air) : straight))
        }
    }
    /// Between the plain tape (0) and this one (1).
    func eased(_ u: Double) -> TapeMap {
        if u >= 1 { return self }
        var m = self
        m.pace = Self.plainPace + (pace - Self.plainPace) * u
        for i in y.indices { m.y[i] = t[i] * Self.plainPace + (y[i] - t[i] * Self.plainPace) * u }
        return m
    }
    private func slot(_ v: Double, _ a: [Double]) -> Int {
        var lo = 0, hi = a.count
        while lo < hi { let m = (lo + hi) / 2; if a[m] <= v { lo = m + 1 } else { hi = m } }
        return lo - 1
    }
    func y(at s: Double) -> Double {
        let i = slot(s, t)
        if i < 0 { return s * pace }
        if i == t.count - 1 { return y[i] + (s - t[i]) * pace }
        return y[i] + (s - t[i]) / (t[i + 1] - t[i]) * (y[i + 1] - y[i])
    }
    func t(at p: Double) -> Double {
        let i = slot(p, y)
        if i < 0 { return p / pace }
        if i == y.count - 1 { return t[i] + (p - y[i]) / pace }
        return t[i] + (p - y[i]) / (y[i + 1] - y[i]) * (t[i + 1] - t[i])
    }
}

/// The lines of a song set in the letters and the width of the window.
final class TapeWords {
    struct Line {
        let t: Double, until: Double?
        let rows: [CTLine]
        let size: CGSize
        let text: String
    }
    let lines: [Line]
    let font: CGFloat, width: CGFloat
    let map: TapeMap
    /// Seconds where nobody sings for a while: there the sound takes the place of the words.
    let gaps: [(from: Double, to: Double)]
    static let rowHeight: CGFloat = 1.34
    /// The middle of the first row of a line is at its second.
    var above: CGFloat { font * 0.67 }

    init(_ list: [LyricLine], font: CGFloat, width: CGFloat, duration: Double) {
        self.font = font; self.width = width
        let face = NSFont.systemFont(ofSize: font, weight: .semibold)
        let lines = list.map { l -> Line in
            let rows = l.text.components(separatedBy: "\n").flatMap { Self.rows($0, face, width) }
            let w = rows.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
            return Line(t: l.t, until: l.until, rows: rows, size: CGSize(width: min(width, ceil(w) + 2), height: (CGFloat(max(1, rows.count)) * font * Self.rowHeight).rounded()), text: l.text)
        }
        self.lines = lines
        let map = TapeMap(rows: lines.map { ($0.t, Double($0.size.height)) })
        self.map = map
        var gaps: [(Double, Double)] = [], from = -9.0
        let up = Double(font * 0.67)
        for l in lines {
            let to = map.t(at: map.y(at: l.t) - up - 14)
            if to - max(0, from) > 5.5 { gaps.append((from, to)) }
            from = map.t(at: map.y(at: l.t) + Double(l.size.height) - up + 12)
        }
        if duration - max(0, from) > 5.5 { gaps.append((from, duration + 9)) }
        self.gaps = gaps
    }

    /// Rows about as long as each other: the narrowest width that takes no more rows.
    private static func rows(_ text: String, _ face: NSFont, _ width: CGFloat) -> [CTLine] {
        // a word with a hyphen stays whole
        let whole = text.replacingOccurrences(of: #"(?<=\S)-(?=\S)"#, with: "-\u{2060}", options: .regularExpression)
        let s = NSAttributedString(string: whole, attributes: [.font: face, .kern: -0.01 * face.pointSize, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
        guard s.length > 0 else { return [] }
        let setter = CTTypesetterCreateWithAttributedString(s)
        func cut(_ w: CGFloat) -> [CFRange] {
            var out: [CFRange] = [], i = 0
            while i < s.length, out.count < 12 { let n = max(1, CTTypesetterSuggestLineBreak(setter, i, Double(w))); out.append(CFRange(location: i, length: n)); i += n }
            return out
        }
        var best = cut(width)
        if best.count > 1, best.count < 12 {
            var lo = width / CGFloat(best.count) * 0.8, hi = width
            while hi - lo > 4 { let m = (lo + hi) / 2, c = cut(m); if c.count <= best.count { hi = m; best = c } else { lo = m } }
        }
        return best.map { CTTypesetterCreateLine(setter, $0) }
    }

    /// The line sung at a second, -1 before the first one.
    func line(at s: Double) -> Int {
        var lo = 0, hi = lines.count
        while lo < hi { let m = (lo + hi) / 2; if lines[m].t <= s { lo = m + 1 } else { hi = m } }
        return lo - 1
    }
    /// 0 beside words, 1 in the middle of a gap.
    func empty(at s: Double) -> Double {
        func ease(_ u: Double) -> Double { let u = min(1, max(0, u)); return u * u * (3 - 2 * u) }
        for g in gaps where s > g.from && s < g.to { return ease((s - g.from) / 1.7) * ease((g.to - s) / 1.7) }
        return 0
    }
    /// Top of a line on the tape.
    func top(_ i: Int, _ map: TapeMap) -> Double { map.y(at: lines[i].t) - Double(above) }

    /// The rows of a line in the context's fill colour; the origin is the line's top left corner, y goes up.
    func draw(_ i: Int, in c: CGContext, height: CGFloat) {
        let lh = font * Self.rowHeight
        c.textMatrix = .identity
        for (n, r) in lines[i].rows.enumerated() {
            var a: CGFloat = 0, d: CGFloat = 0
            CTLineGetTypographicBounds(r, &a, &d, nil)
            c.textPosition = CGPoint(x: 0, y: height - (CGFloat(n) * lh + (lh - a - d) / 2 + a))
            CTLineDraw(r, c)
        }
    }
}

// MARK: - Colours from the cover

struct RGB: Equatable {
    var r, g, b: Double                 // 0...1
    init(_ r: Double, _ g: Double, _ b: Double) { (self.r, self.g, self.b) = (r, g, b) }
    init(hex: UInt32) { self.init(Double((hex >> 16) & 255) / 255, Double((hex >> 8) & 255) / 255, Double(hex & 255) / 255) }
    var luminance: Double {
        func f(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }
    func contrast(_ o: RGB) -> Double { let a = luminance, b = o.luminance; return (max(a, b) + 0.05) / (min(a, b) + 0.05) }
    /// How different two colours look, roughly: 0 the same, 1.7 black and white.
    func away(_ o: RGB) -> Double { ((r - o.r) * (r - o.r) + (g - o.g) * (g - o.g) + (b - o.b) * (b - o.b)).squareRoot() }
    func mixed(_ o: RGB, _ t: Double) -> RGB { RGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t) }
    var hsl: (h: Double, s: Double, l: Double) {
        let M = max(r, g, b), m = min(r, g, b), d = M - m, l = (M + m) / 2
        guard d > 0 else { return (0, 0, l) }
        let h = M == r ? ((g - b) / d + 6).truncatingRemainder(dividingBy: 6) : M == g ? (b - r) / d + 2 : (r - g) / d + 4
        return (h * 60, d / (1 - abs(2 * l - 1)), l)
    }
    init(h: Double, s: Double, l: Double) {
        func f(_ n: Double) -> Double { let k = (n + h / 30).truncatingRemainder(dividingBy: 12); return l - s * min(l, 1 - l) * max(-1, min(k - 3, 9 - k, 1)) }
        self.init(f(0), f(8), f(4))
    }
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    var simd: SIMD4<Float> { SIMD4(Float(r), Float(g), Float(b), 1) }
}

/// What the big screen takes from a cover: the picture, its strongest colour made readable, and the picture turned over at its right
/// edge, out of which the played sound is cut.
struct CoverLook {
    let image: CGImage, fringe: CGImage
    let accent: RGB
    /// Letters on the accent colour.
    var on: RGB { let w = RGB(1, 1, 1), k = RGB(0, 0, 0); return accent.contrast(w) > accent.contrast(k) ? w : k }
    static let need = 4.6

    /// `bar`: the colour of the sound to come. `known`: the accent found from a smaller copy of the same cover, so that it does not change when a sharper one comes.
    init?(_ picture: CGImage, ground: RGB, ink: RGB, bar: RGB, known: RGB? = nil) {
        let side = min(1200, max(picture.width, picture.height))
        guard let square = picture.width == picture.height ? picture : ImageCache.square(picture, side: side) else { return nil }
        image = square
        let a = known ?? Self.main(square).map { Self.readable($0, on: ground) } ?? ink
        accent = a
        guard let f = Self.turned(square, ground: ground, bar: bar, accent: a) else { return nil }
        fringe = f
    }

    private static func pixels(_ i: CGImage, _ n: Int, mirrored: Bool = false) -> (CGContext, UnsafeMutablePointer<UInt8>)? {
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let d = c.data else { return nil }
        c.interpolationQuality = .high
        if mirrored { c.translateBy(x: CGFloat(n), y: 0); c.scaleBy(x: -1, y: 1) }
        c.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
        return (c, d.bindMemory(to: UInt8.self, capacity: n * n * 4))
    }

    /// The hue with the most colour in it; nil for a grey picture.
    static func main(_ i: CGImage) -> RGB? {
        guard let (c, d) = pixels(i, 48) else { return nil }
        defer { withExtendedLifetime(c) {} }                  // the pixels live as long as their context
        var bins = [(r: Double, g: Double, b: Double, w: Double)](repeating: (0, 0, 0, 0), count: 24)
        for k in 0..<(48 * 48) {
            let p = RGB(Double(d[k * 4]) / 255, Double(d[k * 4 + 1]) / 255, Double(d[k * 4 + 2]) / 255), chroma = max(p.r, p.g, p.b) - min(p.r, p.g, p.b)
            guard chroma > 0.09 else { continue }
            let w = chroma * chroma, n = Int(p.hsl.h / 15) % 24
            bins[n].r += p.r * w; bins[n].g += p.g * w; bins[n].b += p.b * w; bins[n].w += w
        }
        let score = bins.indices.map { bins[$0].w + 0.5 * (bins[($0 + 1) % 24].w + bins[($0 + 23) % 24].w) }
        let b = bins[score.indices.max { score[$0] < score[$1] }!]
        return b.w > 4 ? RGB(b.r / b.w, b.g / b.w, b.b / b.w) : nil
    }

    /// The same hue, light or dark enough to be read on this ground.
    static func readable(_ c: RGB, on ground: RGB) -> RGB {
        var (h, s, l) = c.hsl
        let up = ground.luminance < 0.3
        s = max(s, 0.35)
        for _ in 0..<100 {
            let q = RGB(h: h, s: s, l: l)
            if q.contrast(ground) >= need { return q }
            l = min(0.98, max(0.02, l + (up ? 0.01 : -0.01)))
        }
        return up ? RGB(1, 1, 1) : RGB(hex: 0x111111)
    }

    /// Turned over at its right edge; where the picture melts into the ground, or looks like the sound to come, its main colour comes through.
    static func turned(_ i: CGImage, ground: RGB, bar: RGB, accent: RGB) -> CGImage? {
        let n = 400
        guard let (c, d) = pixels(i, n, mirrored: true) else { return nil }
        for k in 0..<(n * n) {
            let p = RGB(Double(d[k * 4]) / 255, Double(d[k * 4 + 1]) / 255, Double(d[k * 4 + 2]) / 255)
            let m = min(1, max(0, (2.7 - p.contrast(ground)) / 1.1, (0.42 - p.away(bar)) / 0.16))
            guard m > 0 else { continue }
            let q = p.mixed(accent, m)
            d[k * 4] = UInt8(q.r * 255); d[k * 4 + 1] = UInt8(q.g * 255); d[k * 4 + 2] = UInt8(q.b * 255)
        }
        return c.makeImage()
    }
}
