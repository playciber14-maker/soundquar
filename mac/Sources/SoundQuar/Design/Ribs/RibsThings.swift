import AppKit
import SwiftUI

// The things on the light table of "На рёбрах": a track is a record cut out of an X-ray film, a playlist a paper envelope with a
// record in it, an album two films on one clip, an artist a chest X-ray with the picture for a head.

extension RibsColor {
    static let kraft: UInt32 = 0xcdbb95        // the archive's paper envelopes
    static let kraftEdge: UInt32 = 0xb7a277
    static let green: UInt32 = 0x1f9a63
    static let amber: UInt32 = 0xf0a21c
    static let litTitle: UInt32 = 0xff9a86     // the playing track on dark film
    static let onFilm: UInt32 = 0xdcebf1
    static let onFilmSoft: UInt32 = 0xa9c4d1
}

extension Font {
    /// The theme's plain face in the sizes of the mockups.
    static func fira(_ size: CGFloat, bold: Bool = false) -> Font { .custom(bold ? "FiraSansCondensed-SemiBold" : "FiraSansCondensed-Regular", size: size) }
}

// MARK: Records

enum FilmRecord {
    enum Kind { case small, card, big
        /// Pixels of the record itself.
        var side: Int { self == .small ? 96 : self == .card ? 384 : 672 }
        /// Room around it for the shadow, a share of its side. The big one turns, so its shadow is a picture of its own.
        var pad: CGFloat { self == .small ? 0.18 : self == .card ? 0.09 : 0 }
        var groove: CGFloat { self == .small ? 0.036 : self == .card ? 0.017 : 0.0085 }
        /// Points it is usually shown at.
        var points: CGFloat { self == .small ? 42 : self == .card ? 191 : 336 }
        func variant(lit: Bool) -> ImageCache.Variant {
            switch self { case .small: return lit ? .discSmallLit : .discSmall; case .card: return lit ? .discLit : .disc; case .big: return lit ? .discBigLit : .discBig }
        }
        static func of(_ size: CGFloat) -> Kind { size <= 60 ? .small : size <= 230 ? .card : .big }
    }

    /// The outline cut with scissors: short straight snips, never quite round.
    static func outline(_ r: CGRect, seed: UInt64) -> CGPath {
        var rng = SeededRandom(seed: (seed ^ 0x9e37_79b9_7f4a_7c15) | 1)
        for _ in 0..<4 { _ = rng.next() }
        func rnd() -> CGFloat { CGFloat(rng.next() % 1000) / 1000 }
        let n = 20 + Int(rnd() * 6), p = CGMutablePath()
        for i in 0..<n {
            let a = (CGFloat(i) + (rnd() - 0.5) * 0.35) / CGFloat(n) * 2 * .pi, q = r.width / 2 * (1 - rnd() * 0.018)
            let c = CGPoint(x: r.midX + q * cos(a), y: r.midY + q * sin(a))
            if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
        }
        p.closeSubpath()
        return p
    }

    static func context(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: RibsFilm.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// The record: cover, a ghost of a bone in it, grooves, the hole. `lit`: in its own colours, without the bone.
    static func cut(_ cover: CGImage?, _ kind: Kind, seed: UInt64, lit: Bool) -> CGImage? {
        let s = CGFloat(kind.side), pad = (s * kind.pad).rounded(), px = s / kind.points, all = Int(s + pad * 2)
        guard let c = context(all, all) else { return nil }
        let r = CGRect(x: pad, y: pad, width: s, height: s), hole = max(2.2 * px, s * 0.022)
        let shape = CGMutablePath()
        shape.addPath(outline(r, seed: seed)); shape.addEllipse(in: CGRect(x: r.midX - hole, y: r.midY - hole, width: hole * 2, height: hole * 2))
        c.interpolationQuality = .high
        c.saveGState()
        if pad > 0 { c.setShadow(offset: CGSize(width: 0, height: -4 * px), blur: 7 * px, color: NSColor(hex: RibsColor.ink).withAlphaComponent(0.3).cgColor) }
        c.setFillColor(NSColor(hex: RibsColor.film).cgColor); c.addPath(shape); c.fillPath(using: .evenOdd)
        c.restoreGState()
        c.addPath(shape); c.clip(using: .evenOdd)
        if let cover {
            let w = CGFloat(cover.width), h = CGFloat(cover.height), k = s / min(w, h)
            c.draw(cover, in: CGRect(x: r.midX - w * k / 2, y: r.midY - h * k / 2, width: w * k, height: h * k))
        }
        if !lit, let bone = RibsFilm.picture(["b\(seed % 6)"]) {
            c.saveGState(); c.setBlendMode(.screen); c.setAlpha(cover == nil ? 1 : 0.7); c.draw(bone, in: r); c.restoreGState()
        }
        c.setLineWidth(0.7 * px)
        var q = s * 0.485, i = 0
        while q > s * 0.2 {
            c.setStrokeColor((lit ? NSColor.white : NSColor(hex: 0xddf0f6)).withAlphaComponent([0.1, 0.2, 0.13, 0.24, 0.09][i % 5]).cgColor)
            c.strokeEllipse(in: CGRect(x: r.midX - q, y: r.midY - q, width: q * 2, height: q * 2))
            q -= s * kind.groove; i += 1
        }
        return c.makeImage()
    }

    /// A record without a cover: only the film.
    static func bare(_ kind: Kind, seed: UInt64) -> CGImage? {
        RibsFilm.kept("bare \(kind) \(seed % 6)") { cut(nil, kind, seed: seed % 6, lit: false) }
    }
    static func bareReady(_ kind: Kind, seed: UInt64) -> CGImage? { RibsFilm.have("bare \(kind) \(seed % 6)") }
}

/// A track's record. The cover is a negative; `lit` (under the pointer, or while it plays) gives it its own colours.
struct FilmDisc: View {
    let url: URL?
    /// For a track without any picture: which bone is on its film.
    var seed = 0
    let size: CGFloat
    var lit = false
    @State private var film: CGImage?
    @State private var colour: CGImage?
    @State private var of: URL?
    @State private var developed = true

    init(url: URL?, seed: Int = 0, size: CGFloat, lit: Bool = false) {
        self.url = url; self.seed = seed; self.size = size; self.lit = lit
        let k = FilmRecord.Kind.of(size)
        _of = State(initialValue: url)
        _film = State(initialValue: url == nil ? FilmRecord.bareReady(k, seed: UInt64(abs(seed))) : ImageCache.shared.cached(url, k.variant(lit: false)))
        _colour = State(initialValue: ImageCache.shared.cached(url, k.variant(lit: true)))
    }

    private var kind: FilmRecord.Kind { .of(size) }

    var body: some View {
        let on = lit, side = size * (1 + 2 * kind.pad)
        ZStack {
            if let film {
                Image(decorative: film, scale: 1).resizable().interpolation(.high).frame(width: side, height: side)
                    .mask(alignment: .top) { Developing(done: developed) }
            }
            if let colour {
                Image(decorative: colour, scale: 1).resizable().interpolation(.high).frame(width: side, height: side)
                    .opacity(on ? 1 : 0).animation(.easeOut(duration: 0.18), value: on)
            }
        }
        .frame(width: size, height: size)
        .background { if film == nil || !developed { Circle().fill(Color(hex: 0xa9b7bd)).padding(size * 0.01) } }     // unexposed film
        .task(id: url) {
            if of != url { of = url; film = ImageCache.shared.cached(url, kind.variant(lit: false)); colour = ImageCache.shared.cached(url, kind.variant(lit: true)) }
            guard film == nil else { return }
            let k = kind, s = UInt64(abs(seed))
            var made: CGImage?
            if url != nil { made = await ImageCache.shared.load(url, k.variant(lit: false)) }
            if made == nil { made = await Task.detached(priority: .userInitiated) { FilmRecord.bare(k, seed: s) }.value }
            guard !Task.isCancelled else { return }
            // the film develops from top to bottom, but never while the page scrolls
            let slow = kind != .small && !ScrollActivity.active && (MotionGate.current?.running ?? false) && !AppMode.stillBackdrop
            developed = !slow; film = made
            if slow { withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.55)) { developed = true } }
        }
        .task(id: on ? url : nil) { if on, colour == nil, let url { colour = await ImageCache.shared.load(url, kind.variant(lit: true)) } }
        .accessibilityHidden(true)
    }

    private struct Developing: View {
        let done: Bool
        var body: some View {
            GeometryReader { g in
                if done { Rectangle() } else {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                        .frame(height: g.size.height * 1.45).offset(y: -g.size.height * 1.45)
                }
            }
        }
    }
}

// MARK: Paper

enum Paper {
    /// The envelope's paper, with its shadow in the picture: `pad` points around it.
    static let pad: CGFloat = 22
    static func picture(_ w: CGFloat, _ h: CGFloat, notch: (from: CGFloat, to: CGFloat, deep: CGFloat), lines: [CGFloat], inset: CGFloat) -> CGImage? {
        RibsFilm.kept("paper \(w)x\(h)") {
            let k: CGFloat = 2, W = Int((w + pad * 2) * k), H = Int((h + pad * 2) * k)
            guard let c = FilmRecord.context(W, H) else { return nil }
            c.scaleBy(x: k, y: k); c.translateBy(x: pad, y: pad + h); c.scaleBy(x: 1, y: -1)      // from the top left corner, as on the page
            let p = CGMutablePath(), d = (notch.to - notch.from) * 0.18
            p.move(to: .zero); p.addLine(to: CGPoint(x: notch.from, y: 0))
            p.addCurve(to: CGPoint(x: (notch.from + notch.to) / 2, y: notch.deep), control1: CGPoint(x: notch.from + d * 0.7, y: notch.deep * 0.72), control2: CGPoint(x: (notch.from + notch.to) / 2 - d * 1.2, y: notch.deep))
            p.addCurve(to: CGPoint(x: notch.to, y: 0), control1: CGPoint(x: (notch.from + notch.to) / 2 + d * 1.2, y: notch.deep), control2: CGPoint(x: notch.to - d * 0.7, y: notch.deep * 0.72))
            p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.closeSubpath()
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -6 * k), blur: 10 * k, color: NSColor(hex: RibsColor.ink).withAlphaComponent(0.26).cgColor)
            c.setFillColor(NSColor(hex: RibsColor.kraft).cgColor); c.addPath(p); c.fillPath()
            c.restoreGState()
            c.setStrokeColor(NSColor(hex: RibsColor.kraftEdge).cgColor); c.setLineWidth(1.5)
            c.move(to: CGPoint(x: 0.75, y: 0)); c.addLine(to: CGPoint(x: 0.75, y: h - 0.75)); c.addLine(to: CGPoint(x: w - 0.75, y: h - 0.75)); c.addLine(to: CGPoint(x: w - 0.75, y: 0)); c.strokePath()
            c.setStrokeColor(NSColor(hex: RibsColor.ink).withAlphaComponent(0.42).cgColor); c.setLineWidth(1)
            for y in lines { c.move(to: CGPoint(x: inset, y: y)); c.addLine(to: CGPoint(x: w - inset, y: y)); c.strokePath() }
            // the fibre of the paper
            if let b = c.data?.bindMemory(to: UInt8.self, capacity: c.bytesPerRow * H) {
                var rng = SeededRandom(seed: 77)
                for y in 0..<H { for x in 0..<W {
                    let o = y * c.bytesPerRow + x * 4
                    guard b[o + 3] == 255 else { continue }
                    let n = Int(rng.next() >> 40 % 9) - 4
                    for q in 0..<3 { b[o + q] = UInt8(min(255, max(0, Int(b[o + q]) + n))) }
                } }
            }
            return c.makeImage()
        }
    }
}

/// A playlist: a paper envelope from the X-ray archive with its record. Under the pointer the record comes up a little.
struct PaperEnvelope: View {
    let title: String, left: String, right: String
    let art: URL?
    let seed: Int
    let size: CGFloat
    var locked = false
    var lit = false

    static func height(_ s: CGFloat) -> CGFloat { s * 0.98 }

    var body: some View {
        let s = size, h = (s * 0.74).rounded(), H = Self.height(s), d = s * 0.86, top = H - h, line = h * 0.62, in_ = s * 0.07
        ZStack(alignment: .topLeading) {
            FilmDisc(url: art, seed: seed, size: d, lit: lit)
                .offset(x: (s - d) / 2 + s * 0.04, y: lit ? -s * 0.06 : 0)
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.24), value: lit)
            if let p = Paper.picture(s, h, notch: (s * 0.36, s * 0.64, s * 0.1), lines: [line, h * 0.84], inset: in_) {
                Image(decorative: p, scale: 2).offset(x: -Paper.pad, y: top - Paper.pad)
            }
            HandText(title.isEmpty ? "Без названия" : title, s * 0.155, color: Color(hex: 0xb8190f))
                .frame(width: s - in_ * 2, height: s * 0.22, alignment: .bottomLeading)
                .offset(x: in_, y: top + line - s * 0.22 + s * 0.012)
            HStack(spacing: 6) {
                Text(left).lineLimit(1)
                Spacer(minLength: 4)
                if locked { Image(systemName: "lock.fill").font(.system(size: 9.5)).accessibilityLabel("Закрытый плейлист") }
                Text(right).lineLimit(1).fixedSize()
            }
            .font(.fira(min(14.5, s * 0.07))).foregroundStyle(Color(hex: RibsColor.ink))
            .frame(width: s - in_ * 2, height: 18).offset(x: in_, y: top + h * 0.84 - 19)
        }
        .frame(width: s, height: H, alignment: .topLeading)
    }
}

// MARK: Films

/// The cover as a flat piece of film; in its own colours under the pointer.
struct FilmPrint: View {
    let url: URL?
    var lit = false
    @State private var film: CGImage?
    @State private var colour: CGImage?
    @State private var of: URL?

    init(url: URL?, lit: Bool = false) {
        self.url = url; self.lit = lit
        _of = State(initialValue: url)
        _film = State(initialValue: ImageCache.shared.cached(url, .film)); _colour = State(initialValue: ImageCache.shared.cached(url, .color))
    }
    var body: some View {
        ZStack {
            Color(hex: RibsColor.film)
            if let film { Image(decorative: film, scale: 1).resizable().scaledToFill() }
            if let colour { Image(decorative: colour, scale: 1).resizable().scaledToFill().opacity(lit ? 1 : 0).animation(.easeOut(duration: 0.18), value: lit) }
        }
        .task(id: url) {
            if of != url { of = url; film = ImageCache.shared.cached(url, .film); colour = ImageCache.shared.cached(url, .color) }
            if film == nil { film = await ImageCache.shared.load(url, .film) }
        }
        .task(id: lit ? url : nil) { if lit, colour == nil { colour = await ImageCache.shared.load(url, .color) } }
        .accessibilityHidden(true)
    }
}

/// An album: its cover and another film behind it, on one clip.
struct AlbumFilms: View {
    let art: URL?
    let seed: Int
    let size: CGFloat
    var lit = false
    var body: some View {
        ZStack {
            FilmPicture(["b\((abs(seed) + 2) % 6)"]).rotationEffect(.degrees(lit ? (seed % 2 == 0 ? 7 : -7) : (seed % 2 == 0 ? 4 : -4)))
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.24), value: lit)
            FilmPrint(url: art, lit: lit).frame(width: size, height: size).clipped().background { FilmShadow(radius: 2) }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .top) { FilmClip().offset(y: -8) }
    }
}

/// An artist: a chest X-ray, their picture for a head.
struct ChestFilm: View {
    let art: URL?
    let size: CGFloat
    var lit = false
    static func height(_ s: CGFloat) -> CGFloat { s * 1.2 }
    var body: some View {
        let s = size, H = Self.height(s)
        ZStack(alignment: .topLeading) {
            Color(hex: RibsColor.film)
            FilmPicture(["chest"]).frame(width: s, height: s * 150 / 160).offset(y: H - s * 150 / 160)
            LinearGradient(colors: [Color(hex: 0x08111e), Color(hex: 0x08111e).opacity(0)], startPoint: .init(x: 0, y: 0.72), endPoint: .bottom).frame(height: s * 0.34)
            FilmPrint(url: art, lit: lit).frame(width: s * 0.46, height: s * 0.46).clipShape(Ellipse().inset(by: s * 0.02)).offset(x: s * 0.27, y: s * 0.09)
        }
        .frame(width: s, height: H).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .background { FilmShadow(radius: 4) }
    }
}

/// Two lines under a thing on the table: what it is and whose.
struct Caption: View {
    let title: String, detail: String
    var red = false
    var width: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.isEmpty ? "Без названия" : title).font(.fira(16.5, bold: true)).foregroundStyle(red ? Palette.defaultAccent : Palette.textPrimary).lineLimit(1)
                .background { if red { DrawnRing(width: 2.2, seed: 21).padding(.horizontal, -14).padding(.vertical, -6) } }
            Text(detail).font(.fira(15)).foregroundStyle(Palette.textSecondary).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }
}

/// A long bone in a strip of film: how much of something there is. Its ends keep their shape at any length.
struct BoneStrip: View {
    var tint: FilmTint = .film
    var height: CGFloat = 24
    var body: some View {
        if let i = RibsFilm.picture(["strip"], tint) {
            Image(decorative: i, scale: 78 / height).resizable(capInsets: EdgeInsets(top: 0, leading: height * 1.05, bottom: 0, trailing: height * 1.05))
                .frame(height: height).clipShape(RoundedRectangle(cornerRadius: 3)).accessibilityHidden(true)
        }
    }
}

/// Nothing found: a fish skeleton.
struct FishFilm: View {
    var width: CGFloat = 380
    var body: some View {
        HangingFilm(size: CGSize(width: width, height: width * 120 / 260)) { FilmPicture(["fish"]) }
            .rotationEffect(.degrees(-1.5)).accessibilityHidden(true)
    }
}

/// The green tick of "Синхронизировано".
struct PencilTick: View {
    var body: some View {
        Canvas { c, _ in
            let p = [(1, 9), (3.4, 12.6), (6.4, 17.4), (10.6, 10.2), (17.8, 0.6)].map { CGPoint(x: $0.0, y: $0.1) }
            c.fill(Wax.path(p, width: 3.4, seed: 9), with: .color(Color(hex: 0x1a7048)))
        }
        .frame(width: 20, height: 20).accessibilityHidden(true)
    }
}
