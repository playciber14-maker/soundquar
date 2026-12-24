import SwiftUI

// The red grease pencil: leader lines and rings. A line has an uneven width and a little wobble, always the same for the same seed.

enum Wax {
    static func path(_ p: [CGPoint], width: CGFloat, seed: UInt64) -> Path {
        var rng = SeededRandom(seed: seed &* 2_654_435_761 | 1)
        func rnd() -> CGFloat { CGFloat(rng.next() % 1000) / 1000 }
        let n = p.count
        guard n > 2 else { return Path() }
        var up: [CGPoint] = [], down: [CGPoint] = []
        for i in 0..<n {
            let a = p[max(0, i - 1)], b = p[min(n - 1, i + 1)], l = max(0.001, hypot(b.x - a.x, b.y - a.y))
            let nx = -(b.y - a.y) / l, ny = (b.x - a.x) / l, k = width * (0.72 + rnd() * 0.5) * (i == 0 || i == n - 1 ? 0.45 : 1) / 2, j = (rnd() - 0.5) * 0.8
            up.append(CGPoint(x: p[i].x + nx * k + j, y: p[i].y + ny * k + j)); down.append(CGPoint(x: p[i].x - nx * k + j, y: p[i].y - ny * k + j))
        }
        return PencilLine.smooth(up + down.reversed())
    }
    /// A slightly bent line from `a` to `b`; `bend` is how far its middle leaves the straight line.
    static func curve(_ a: CGPoint, _ b: CGPoint, bend: CGFloat = 0, width: CGFloat = 2.2, seed: UInt64 = 5) -> Path {
        let nx = -(b.y - a.y), ny = b.x - a.x, l = max(1, hypot(nx, ny))
        return path((0..<9).map { i in
            let t = CGFloat(i) / 8, q = 4 * t * (1 - t) * bend
            return CGPoint(x: a.x + (b.x - a.x) * t + nx / l * q, y: a.y + (b.y - a.y) * t + ny / l * q)
        }, width: width, seed: seed)
    }
}

/// A ring drawn around something: the ends pass each other, as by hand.
struct PencilRing: Shape {
    var width: CGFloat = 2.6
    var seed: UInt64 = 11
    /// How much of the ring is drawn already.
    var drawn: CGFloat = 1
    var animatableData: CGFloat { get { drawn } set { drawn = newValue } }

    func path(in r: CGRect) -> Path {
        let n = max(3, Int((30 * drawn).rounded()))
        return Wax.path((0...n).map { i in
            let a = -2.5 + CGFloat(i) / 30 * 6.9, k = CGFloat(i)
            return CGPoint(x: r.midX + (r.width / 2 + k * 0.09) * cos(a), y: r.midY + (r.height / 2 - k * 0.05) * sin(a) + sin(a * 2) * 0.8)
        }, width: width, seed: seed)
    }
}

/// The ring appears with one movement of the hand (instantly when effects are off).
struct DrawnRing: View {
    var width: CGFloat = 2.6
    var seed: UInt64 = 11
    @State private var drawn: CGFloat = AppMode.preview ? 1 : 0

    var body: some View {
        PencilRing(width: width, seed: seed, drawn: drawn).fill(Color(hex: RibsColor.pencil))
            .allowsHitTesting(false).accessibilityHidden(true)
            .onAppear {
                guard drawn < 1 else { return }
                if MotionGate.current?.running ?? false { withAnimation(.timingCurve(0.77, 0, 0.175, 1, duration: 0.45)) { drawn = 1 } } else { drawn = 1 }
            }
    }
}

/// Lines from places on a film to the words about them, all in one drawing.
struct Leaders: View {
    struct Line: Equatable { var from: CGPoint, to: CGPoint; var bend: CGFloat = 8; var red = true }
    let lines: [Line]
    var body: some View {
        Canvas { ctx, _ in
            for (i, l) in lines.enumerated() {
                let c = GraphicsContext.Shading.color(Color(hex: l.red ? RibsColor.pencil : 0x2f4450))
                ctx.fill(Wax.curve(l.from, l.to, bend: l.bend, seed: UInt64(i + 3)), with: c)
                ctx.fill(Path(ellipseIn: CGRect(x: l.from.x - 3, y: l.from.y - 3, width: 6, height: 6)), with: c)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Words in the pencil's hand; letters it does not have go into the plain face. Too long a text gets smaller.
struct HandText: View {
    let text: String
    let size: CGFloat
    var color = Palette.ornament
    init(_ text: String, _ size: CGFloat, color: Color = Palette.ornament) { self.text = text; self.size = size; self.color = color }
    var body: some View {
        Text(text).font(PencilTitle.hand(text, size)).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.55)
    }
}
