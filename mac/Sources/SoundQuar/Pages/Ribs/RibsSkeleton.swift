import SwiftUI

/// The Catalog's skeleton: every bone is a genre chart. The bone under the pointer (or of the genre under it) lights up red.
enum Skeleton {
    static let film = CGSize(width: 400, height: 750)
    /// The places of the bones a line starts from, on the film; the charts take the bones in this order.
    static let bones: [CGPoint] = {
        let j: [(CGFloat, CGFloat)] = [(88, 58), (205, 150), (158, 300), (216, 290), (150, 548), (312, 520), (74, 196), (205, 196), (172, 440), (286, 372), (176, 652), (258, 606)]
        return j.map { CGPoint(x: $0.0, y: $0.1 + 24) }
    }()
    /// Bones with their words on the left, from top to bottom, and on the right.
    static let left = [0, 6, 2, 8, 4, 10], right = [1, 7, 3, 9, 5, 11]
    static let leftY: [CGFloat] = [42, 182, 300, 418, 540, 640], rightY: [CGFloat] = [96, 166, 262, 384, 498, 600]
    static let elbow = CGPoint(x: 74, y: 220), sparkler = CGPoint(x: 102, y: 14)

    static func parts(_ dressed: Bool) -> [String] { ["skeleton", "skeleton-head"] + (dressed ? ["skeleton-horns"] : []) }
    static func all(_ dressed: Bool) -> [String] { parts(dressed) + ["skeleton-arm"] + (dressed ? ["skeleton-spark"] : []) }
}

struct SkeletonFilm: View {
    let width: CGFloat
    let dressed: Bool
    /// How many bones have a genre.
    let count: Int
    @Binding var lit: Int?
    let open: (Int) -> Void

    var body: some View {
        let k = width / Skeleton.film.width, H = Skeleton.film.height * k
        ZStack(alignment: .topLeading) {
            FilmPicture(Skeleton.parts(dressed))
            WavingArm(dressed: dressed, k: k)
            if let i = lit, RibsFilm.skeletonBoxes.indices.contains(i) {
                let b = RibsFilm.skeletonBoxes[i], names = Skeleton.all(dressed)
                Developed("bone \(i) \(dressed)") { RibsFilm.skeletonBone(i, names) }
                    .frame(width: b.width * width, height: b.height * H).offset(x: b.minX * width, y: b.minY * H).transition(.opacity).id(i)
            }
        }
        .frame(width: width, height: H, alignment: .topLeading)
        .animation(.easeOut(duration: 0.16), value: lit)
        .contentShape(Rectangle())
        .onContinuousHover { p in
            guard case .active(let at) = p, !ScrollActivity.active else { if lit != nil { lit = nil }; return }
            let i = RibsFilm.skeletonBone(at: CGPoint(x: at.x / width, y: at.y / H)).flatMap { $0 < count ? $0 : nil }
            if i != lit { lit = i }
        }
        .onTapGesture { p in if let i = RibsFilm.skeletonBone(at: CGPoint(x: p.x / width, y: p.y / H)), i < count { open(i) } }
    }
}

/// The raised forearm with its sparkler. It waves when the page is opened, but not every time one passes by.
struct WavingArm: View {
    let dressed: Bool
    let k: CGFloat
    @EnvironmentObject private var motion: MotionGate
    @State private var arm: CGImage?
    @State private var wire: CGImage?
    @State private var waves = 0
    private static var waved = -Double.infinity

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if AppMode.stillBackdrop { still } else if let arm {
                let full = motion.running && !motion.calm
                ArmLayers(arm: arm, wire: dressed ? wire : nil, sparks: dressed ? Sparkler.frames : [], k: k, waves: waves, running: full)
                    .background { PageOpened(action: open) }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
        .task {
            guard !AppMode.stillBackdrop, arm == nil else { return }
            let made = await Task.detached(priority: .userInitiated) { (RibsFilm.picture(["skeleton-arm"], .film, .light), RibsFilm.picture(["skeleton-spark"], .film, .light)) }.value
            (arm, wire) = made
        }
    }
    private func open() {
        let now = CACurrentMediaTime()
        guard motion.running, !motion.calm, now - Self.waved > 60 else { return }
        Self.waved = now; waves += 1
    }
    @ViewBuilder private var still: some View {
        let a = RibsFilm.place("skeleton-arm"), s = RibsFilm.place("skeleton-spark")
        FilmPicture(["skeleton-arm"], look: .light).frame(width: a.width * k, height: a.height * k).offset(x: a.minX * k, y: a.minY * k)
        if dressed {
            FilmPicture(["skeleton-spark"], look: .light).frame(width: s.width * k, height: s.height * k).offset(x: s.minX * k, y: s.minY * k)
            Sparkler(k: k).offset(x: Skeleton.sparkler.x * k - 40 * k, y: Skeleton.sparkler.y * k - 40 * k)
        }
    }
}

/// The burning end of a sparkler.
struct Sparkler: View {
    let k: CGFloat
    static func draw(_ ctx: GraphicsContext, _ k: CGFloat, turn: Int = 0) {
        let c = CGPoint(x: 40 * k, y: 40 * k)
        let glow = Gradient(colors: [Color(hex: 0xffb347).opacity(0.62), Color(hex: 0xf0a21c).opacity(0.2), .clear])
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 36 * k, y: c.y - 36 * k, width: 72 * k, height: 72 * k)), with: .radialGradient(glow, center: c, startRadius: 0, endRadius: 36 * k))
        for i in 0..<22 {
            let a = (Double(i) + Double(turn) * 0.37) / 22 * 2 * .pi, l = 7 + CGFloat(((i + turn * 3) * 7) % 5) * 4
            var p = Path()
            p.move(to: CGPoint(x: c.x + 4 * k * cos(a), y: c.y + 4 * k * sin(a))); p.addLine(to: CGPoint(x: c.x + (4 + l) * k * cos(a), y: c.y + (4 + l) * k * sin(a)))
            ctx.stroke(p, with: .color(Color(hex: i % 3 == 0 ? 0xffe9b0 : RibsColor.amber)), style: StrokeStyle(lineWidth: 1.5 * k, lineCap: .round))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3 * k, y: c.y - 3 * k, width: 6 * k, height: 6 * k)), with: .color(Color(hex: 0xfff6dc)))
    }
    /// The burning in eight pictures, made once.
    @MainActor static let frames: [CGImage] = (0..<8).compactMap { n in
        let r = ImageRenderer(content: Canvas { c, _ in draw(c, 1, turn: n) }.frame(width: 80, height: 80))
        r.scale = 2
        return r.cgImage
    }
    var body: some View { Canvas { c, _ in Self.draw(c, k) }.frame(width: 80 * k, height: 80 * k).accessibilityHidden(true) }
}

/// A genre's name next to its bone: opens the genre's chart.
struct GenreButton: View {
    let name: String
    var size: CGFloat = 29
    let on: Bool
    var hover: (Bool) -> Void = { _ in }
    let action: () -> Void
    var body: some View {
        Button(action: action) { HandText(name, size, color: on ? Color(hex: RibsColor.pencil) : Palette.ornament).contentShape(Rectangle()) }
            .buttonStyle(.plain).onHover(perform: hover).help("Чарт «\(name)»").accessibilityLabel("Чарт: \(name)")
    }
}

/// Things in a line that goes on in the next one when it is full.
struct FlowRow: Layout {
    var gap: CGFloat = 22, down: CGFloat = 6
    private func place(_ s: Subviews, _ w: CGFloat) -> (size: CGSize, at: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, at: [CGPoint] = []
        for v in s {
            let z = v.sizeThatFits(.unspecified)
            if x > 0, x + z.width > w { x = 0; y += line + down; line = 0 }
            at.append(CGPoint(x: x, y: y)); x += z.width + gap; line = max(line, z.height)
        }
        return (CGSize(width: w.isFinite ? w : max(0, x - gap), height: y + line), at)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(subviews, proposal.width ?? .infinity).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(subviews, b.width).at) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}
