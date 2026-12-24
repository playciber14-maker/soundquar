import AppKit
import ImageIO
import SwiftUI

// The still X-rays of the pages of "На рёбрах". The files (Resources/xray/pages, drawn by scripts/xray/pages.mjs) hold one grey
// channel: how much light the bone stops. Here they get their grain and the colour of the film. Home's living X-rays are in Design/XRay.

/// The light behind a film: the usual blue one or a coloured lamp.
enum FilmTint: String, CaseIterable, Sendable {
    case film, red, amber, green
    private static let tables: [FilmTint: [UInt8]] = Dictionary(uniqueKeysWithValues: allCases.map { t in
        (t, FilmRamp.table([[.film: FilmRamp.film, .red: FilmRamp.red, .amber: FilmRamp.amber, .green: FilmRamp.green][t]!]))
    })
    /// 256 × RGBA.
    var table: [UInt8] { Self.tables[self]! }
    /// The garland's order.
    static func bulb(_ i: Int) -> FilmTint { [.red, .amber, .green][((i % 3) + 3) % 3] }
}

enum RibsFilm {
    /// One grey picture: 0 is bare film, 255 is dense bone.
    struct Grey: Sendable { let w: Int, h: Int; let scale: CGFloat; var px: [UInt8] }
    enum Look: String, Sendable {
        case film       // the whole film, with grain
        case light      // only what is brighter than bare film: laid over another film it adds up with it, like a second exposure
        case cut        // the bone alone, cut out with scissors, for the bare table
    }

    /// Where every picture lies on its film, in points.
    static let places: [String: CGRect] = {
        guard let u = AppResources.url("xray/pages/pages.json"), let d = try? Data(contentsOf: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: [Double]] else { return [:] }
        return j.compactMapValues { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
    }()
    static func place(_ n: String) -> CGRect { places[n] ?? .zero }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var greys: [String: Grey] = [:]
    nonisolated(unsafe) private static var made: [String: CGImage] = [:]

    static func grey(_ name: String) -> Grey? {
        lock.lock(); let have = greys[name]; lock.unlock()
        if let have { return have }
        guard let r = places[name], let u = AppResources.url("xray/pages/\(name).png"), let s = CGImageSourceCreateWithURL(u as CFURL, nil),
              let i = CGImageSourceCreateImageAtIndex(s, 0, nil), i.bitsPerPixel == 8, let d = i.dataProvider?.data as Data? else { return nil }
        var px = [UInt8](repeating: 0, count: i.width * i.height)
        for y in 0..<i.height { for x in 0..<i.width { px[y * i.width + x] = d[y * i.bytesPerRow + x] } }
        let g = Grey(w: i.width, h: i.height, scale: CGFloat(i.width) / r.width, px: px)
        lock.lock(); greys[name] = g; lock.unlock()
        return g
    }

    /// Several exposures on one film: the first picture is the film, the rest lie on it where they were cut from.
    static func stack(_ names: [String]) -> Grey? {
        guard let first = names.first, var out = grey(first) else { return nil }
        let o = place(first).origin
        for n in names.dropFirst() {
            guard let g = grey(n) else { return nil }
            let r = place(n), dx = Int(((r.minX - o.x) * out.scale).rounded()), dy = Int(((r.minY - o.y) * out.scale).rounded())
            for y in 0..<g.h where y + dy >= 0 && y + dy < out.h {
                for x in 0..<g.w where x + dx >= 0 && x + dx < out.w {
                    let k = (y + dy) * out.w + x + dx
                    let a = 255 - Int(out.px[k]), b = 255 - Int(g.px[y * g.w + x])
                    out.px[k] = UInt8(255 - a * b / 255)
                }
            }
        }
        return out
    }

    private static let bare = 5         // bare film is not quite black
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func image(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        guard let p = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func colour(_ g: Grey, _ tint: FilmTint, _ look: Look, seed: UInt64 = 3) -> CGImage? {
        let t = tint.table
        var out = [UInt8](repeating: 255, count: g.w * g.h * 4), rng = SeededRandom(seed: seed &* 2_654_435_761 | 1)
        let bg = (0..<3).map { Double(FilmTint.film.table[bare * 4 + $0]) }
        // the colour of every grey value once, then only copied
        var lut = [UInt8](repeating: 0, count: 1024)
        for v in 0..<256 {
            let q = min(255, v + bare), c = (0..<3).map { Double(t[q * 4 + $0]) }
            switch look {
            case .film: for k in 0..<3 { lut[v * 4 + k] = UInt8(c[k]) }; lut[v * 4 + 3] = 255
            case .light:
                let a = min(1, max(0, (0..<3).map { (c[$0] - bg[$0]) / (255 - bg[$0]) }.max()!))
                for k in 0..<3 { lut[v * 4 + k] = UInt8(min(a * 255, max(0, c[k] - bg[k] * (1 - a))).rounded()) }
                lut[v * 4 + 3] = UInt8((a * 255).rounded())
            case .cut:
                let a = min(1, max(0, (Double(v) - 58) / 30))
                for k in 0..<3 { lut[v * 4 + k] = UInt8((c[k] * a).rounded()) }
                lut[v * 4 + 3] = UInt8((a * 255).rounded())
            }
        }
        g.px.withUnsafeBufferPointer { p in out.withUnsafeMutableBufferPointer { o in lut.withUnsafeBufferPointer { l in
            var bits: UInt64 = 0, left = 0
            for i in 0..<p.count {
                var v = Int(p[i])
                if look == .film {
                    if left == 0 { bits = rng.next(); left = 16 }
                    v = min(255, max(0, v + Int(bits & 7) - 3)); bits >>= 4; left -= 1
                }
                for k in 0..<4 { o[i * 4 + k] = l[v * 4 + k] }
            }
        } } }
        return image(out, g.w, g.h)
    }

    /// A picture made once and kept. `names`: the film and what lies on it.
    static func picture(_ names: [String], _ tint: FilmTint = .film, _ look: Look = .film) -> CGImage? {
        kept(key(names, tint, look)) { develop(names, tint, look) }
    }
    static func key(_ n: [String], _ t: FilmTint, _ l: Look) -> String { "\(n.joined(separator: "+")) \(t.rawValue) \(l.rawValue)" }
    static func develop(_ names: [String], _ tint: FilmTint, _ look: Look) -> CGImage? { stack(names).flatMap { colour($0, tint, look) } }
    static func have(_ key: String) -> CGImage? { lock.lock(); defer { lock.unlock() }; return made[key] }
    static func kept(_ key: String, _ make: () -> CGImage?) -> CGImage? {
        if let i = have(key) { return i }
        guard let i = make() else { return nil }
        lock.lock(); made[key] = i; lock.unlock()
        return i
    }

    // MARK: Lit places

    /// What a map says about every point of a film (0: nothing), as fine as the film itself.
    /// `part`: only this piece of the film (0...1 of its sides).
    private static func lit(_ names: [String], _ map: String, _ tint: FilmTint, part: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), _ on: (UInt8) -> Bool) -> CGImage? {
        guard let g = stack(names), let m = grey(map) else { return nil }
        let t = tint.table, x0 = Int(part.minX * CGFloat(g.w)), y0 = Int(part.minY * CGFloat(g.h))
        let W = min(g.w - x0, Int((part.width * CGFloat(g.w)).rounded())), H = min(g.h - y0, Int((part.height * CGFloat(g.h)).rounded()))
        guard W > 0, H > 0 else { return nil }
        var out = [UInt8](repeating: 0, count: W * H * 4)
        for y in y0..<y0 + H {
            let my = min(m.h - 1, y * m.h / g.h)
            for x in x0..<x0 + W {
                let v = Int(g.px[y * g.w + x])
                guard v > 14, on(m.px[my * m.w + min(m.w - 1, x * m.w / g.w)]) else { continue }
                let q = min(255, v + bare), a = min(1, Double(v - 14) / 22), o = ((y - y0) * W + x - x0) * 4
                for k in 0..<3 { out[o + k] = UInt8((Double(t[q * 4 + k]) * a).rounded()) }
                out[o + 3] = UInt8((a * 255).rounded())
            }
        }
        return image(out, W, H)
    }

    /// The box around every bone of the skeleton, 0...1 of the film's sides.
    static let skeletonBoxes: [CGRect] = {
        guard let m = grey("skeleton-map") else { return [] }
        var box = [(Int, Int, Int, Int)](repeating: (Int.max, Int.max, -1, -1), count: 13)
        for y in 0..<m.h { for x in 0..<m.w {
            let v = Int(m.px[y * m.w + x])
            guard v > 0, v < 13 else { continue }
            box[v] = (min(box[v].0, x), min(box[v].1, y), max(box[v].2, x), max(box[v].3, y))
        } }
        let w = CGFloat(m.w), h = CGFloat(m.h)
        return box.dropFirst().map { b in b.2 < 0 ? .zero : CGRect(x: CGFloat(b.0) / w, y: CGFloat(b.1) / h, width: CGFloat(b.2 - b.0 + 1) / w, height: CGFloat(b.3 - b.1 + 1) / h) }
    }()
    /// A bone of the skeleton under a red lamp: only its own box.
    static func skeletonBone(_ i: Int, _ film: [String]) -> CGImage? {
        guard skeletonBoxes.indices.contains(i) else { return nil }
        return lit(film, "skeleton-map", .red, part: skeletonBoxes[i]) { $0 == UInt8(i + 1) }
    }
    /// Which bone of the skeleton lies at a point of its film (0...1 of its sides); nil on bare film.
    static func skeletonBone(at p: CGPoint) -> Int? { mark("skeleton-map", p).map { $0 - 1 } }
    /// A finger of the hand, lit from its root up to `share` of its length.
    static func finger(_ i: Int, share: Double, tint: FilmTint, _ film: [String]) -> CGImage? {
        let end = fingerEnd(share)
        return lit(film, "hand-map", tint) { $0 > 0 && Int($0 - 1) / 50 == i && ($0 - 1) % 50 < end }
    }
    static func fingerEnd(_ share: Double) -> UInt8 { UInt8(min(50, max(0, (0.32 + 0.68 * share) * 50))) }
    static func finger(at p: CGPoint) -> Int? { mark("hand-map", p).map { ($0 - 1) / 50 } }
    private static func mark(_ map: String, _ p: CGPoint) -> Int? {
        guard let m = grey(map), p.x >= 0, p.y >= 0, p.x < 1, p.y < 1 else { return nil }
        let k = Int(m.px[Int(p.y * CGFloat(m.h)) * m.w + Int(p.x * CGFloat(m.w))])
        return k == 0 ? nil : k
    }

    /// The long film of History: soft tissue along the spine at `x` (0...1), the same all the way down, so it is one repeating tile.
    static func spineTile(width: Int, x: Double) -> CGImage? {
        kept("spine tile \(width) \(x)") {
            let h = 256
            var g = Grey(w: width, h: h, scale: 1, px: [UInt8](repeating: 0, count: width * h))
            for i in 0..<width {
                let q: Double = (Double(i) / Double(width) - x) * 300 / 64
                let thick: Double = max(0, 1 - q * q).squareRoot()
                let v = UInt8(255 * (1 - exp(-0.166 * thick)))
                for y in 0..<h { g.px[y * width + i] = v }
            }
            return colour(g, .film, .film)
        }
    }
}

/// A picture made away from the main thread and kept; until then `wait` (or nothing).
struct Developed: View {
    let key: String
    var wait: Color?
    let make: @Sendable () -> CGImage?
    @State private var image: CGImage?

    init(_ key: String, wait: Color? = nil, make: @escaping @Sendable () -> CGImage?) {
        self.key = key; self.wait = wait; self.make = make
        _image = State(initialValue: AppMode.preview ? RibsFilm.kept(key, make) : RibsFilm.have(key))
    }
    var body: some View {
        ZStack {
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) } else if let wait { wait }
        }
        .task(id: key) {
            if let i = RibsFilm.have(key) { image = i; return }
            let (k, m) = (key, make)
            image = await Task.detached(priority: .userInitiated) { RibsFilm.kept(k, m) }.value
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// An X-ray on the page; the film is dark until it is developed.
struct FilmPicture: View {
    let names: [String]
    var tint: FilmTint = .film
    var look: RibsFilm.Look = .film
    init(_ names: [String], tint: FilmTint = .film, look: RibsFilm.Look = .film) { self.names = names; self.tint = tint; self.look = look }
    var body: some View {
        let (n, t, l) = (names, tint, look)
        Developed(RibsFilm.key(n, t, l), wait: l == .film ? Color(hex: RibsColor.film) : nil) { RibsFilm.develop(n, t, l) }
    }
}

/// A film hanging on the rail: its shadow on the table and the clips that hold it.
struct HangingFilm<Content: View>: View {
    let size: CGSize
    var radius: CGFloat = 5
    /// Middles of the clips.
    var clips: [CGFloat] = []
    @ViewBuilder var content: Content

    var body: some View {
        content.frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background { FilmShadow(radius: radius) }
            .overlay(alignment: .topLeading) { ForEach(clips, id: \.self) { x in FilmClip().offset(x: x - 13, y: -7) } }
    }
}

/// The soft shadow under a film: one small picture stretched under every film (a live shadow is worked out again on every
/// frame of scrolling).
struct FilmShadow: View {
    var radius: CGFloat = 5
    private static let pad: CGFloat = 26
    private static func picture(_ r: CGFloat) -> CGImage? {
        RibsFilm.kept("film shadow \(r)") {
            let k: CGFloat = 2, core = r * 2 + 8, n = Int((core + pad * 2) * k)
            guard let c = FilmRecord.context(n, n) else { return nil }
            c.setShadow(offset: CGSize(width: 0, height: -6 * k), blur: 10 * k, color: NSColor(hex: RibsColor.ink).withAlphaComponent(0.26).cgColor)
            c.setFillColor(NSColor(hex: RibsColor.film).cgColor)
            c.addPath(CGPath(roundedRect: CGRect(x: pad * k, y: pad * k, width: core * k, height: core * k), cornerWidth: r * k, cornerHeight: r * k, transform: nil)); c.fillPath()
            return c.makeImage()
        }
    }
    var body: some View {
        if let i = Self.picture(radius) {
            let e = Self.pad + radius + 2
            Image(decorative: i, scale: 2).resizable(capInsets: EdgeInsets(top: e, leading: e, bottom: e, trailing: e)).padding(-Self.pad).allowsHitTesting(false)
        }
    }
}
