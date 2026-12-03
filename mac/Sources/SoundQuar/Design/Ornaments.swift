import SwiftUI

// Vector ornaments of the presets, drawn in code (no images). Each is a Shape that fills its rect,
// so it can be used as a view or drawn inside a Canvas: `ctx.fill(Bat().path(in: r), with: ...)`.

/// A Latin cross with flared (gothic) ends.
struct GothicCross: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let bar = w * 0.22                  // thickness
        let cx = r.midX, armY = r.minY + h * 0.30
        let flare = bar * 0.55
        var p = Path()
        // vertical beam
        p.move(to: CGPoint(x: cx - bar / 2 - flare, y: r.minY))
        p.addLine(to: CGPoint(x: cx + bar / 2 + flare, y: r.minY))
        p.addLine(to: CGPoint(x: cx + bar / 2, y: r.minY + bar * 1.2))
        p.addLine(to: CGPoint(x: cx + bar / 2, y: armY - bar / 2))
        // right arm
        p.addLine(to: CGPoint(x: r.maxX - bar * 1.2, y: armY - bar / 2))
        p.addLine(to: CGPoint(x: r.maxX, y: armY - bar / 2 - flare))
        p.addLine(to: CGPoint(x: r.maxX, y: armY + bar / 2 + flare))
        p.addLine(to: CGPoint(x: r.maxX - bar * 1.2, y: armY + bar / 2))
        p.addLine(to: CGPoint(x: cx + bar / 2, y: armY + bar / 2))
        // foot
        p.addLine(to: CGPoint(x: cx + bar / 2, y: r.maxY - bar * 1.2))
        p.addLine(to: CGPoint(x: cx + bar / 2 + flare, y: r.maxY))
        p.addLine(to: CGPoint(x: cx - bar / 2 - flare, y: r.maxY))
        p.addLine(to: CGPoint(x: cx - bar / 2, y: r.maxY - bar * 1.2))
        p.addLine(to: CGPoint(x: cx - bar / 2, y: armY + bar / 2))
        // left arm
        p.addLine(to: CGPoint(x: r.minX + bar * 1.2, y: armY + bar / 2))
        p.addLine(to: CGPoint(x: r.minX, y: armY + bar / 2 + flare))
        p.addLine(to: CGPoint(x: r.minX, y: armY - bar / 2 - flare))
        p.addLine(to: CGPoint(x: r.minX + bar * 1.2, y: armY - bar / 2))
        p.addLine(to: CGPoint(x: cx - bar / 2, y: armY - bar / 2))
        p.addLine(to: CGPoint(x: cx - bar / 2, y: r.minY + bar * 1.2))
        p.closeSubpath()
        return p
    }
}

/// A pointed (lancet) arch: straight sides, two arcs meeting in a point at the top.
struct PointedArch: Shape {
    var shoulder: CGFloat = 0.42       // share of the height taken by the pointed top
    func path(in r: CGRect) -> Path {
        let top = r.minY, spring = r.minY + r.height * shoulder
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: spring))
        p.addQuadCurve(to: CGPoint(x: r.midX, y: top), control: CGPoint(x: r.minX, y: top + (spring - top) * 0.15))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: spring), control: CGPoint(x: r.maxX, y: top + (spring - top) * 0.15))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// A bat with spread wings. `flap` 0...1 lifts the wing tips.
struct Bat: Shape {
    var flap: CGFloat = 0.5
    var animatableData: CGFloat { get { flap } set { flap = newValue } }
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, cx = r.midX, cy = r.midY
        let tipY = r.minY + h * (0.05 + 0.5 * (1 - flap))
        var p = Path()
        p.move(to: CGPoint(x: cx, y: cy - h * 0.18))                         // head
        p.addLine(to: CGPoint(x: cx - w * 0.05, y: cy - h * 0.34))             // left ear
        p.addLine(to: CGPoint(x: cx - w * 0.07, y: cy - h * 0.12))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: tipY), control: CGPoint(x: cx - w * 0.3, y: cy - h * 0.35))
        // scalloped lower edge of the left wing
        p.addQuadCurve(to: CGPoint(x: cx - w * 0.33, y: cy + h * 0.1), control: CGPoint(x: r.minX + w * 0.1, y: cy + h * 0.05))
        p.addQuadCurve(to: CGPoint(x: cx - w * 0.16, y: cy + h * 0.14), control: CGPoint(x: cx - w * 0.26, y: cy - h * 0.02))
        p.addQuadCurve(to: CGPoint(x: cx, y: cy + h * 0.3), control: CGPoint(x: cx - w * 0.06, y: cy + h * 0.05))
        p.addQuadCurve(to: CGPoint(x: cx + w * 0.16, y: cy + h * 0.14), control: CGPoint(x: cx + w * 0.06, y: cy + h * 0.05))
        p.addQuadCurve(to: CGPoint(x: cx + w * 0.33, y: cy + h * 0.1), control: CGPoint(x: cx + w * 0.26, y: cy - h * 0.02))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: tipY), control: CGPoint(x: r.maxX - w * 0.1, y: cy + h * 0.05))
        p.addQuadCurve(to: CGPoint(x: cx + w * 0.07, y: cy - h * 0.12), control: CGPoint(x: cx + w * 0.3, y: cy - h * 0.35))
        p.addLine(to: CGPoint(x: cx + w * 0.05, y: cy - h * 0.34))            // right ear
        p.closeSubpath()
        return p
    }
}

/// A classic sheet ghost with a wavy hem. `wave` shifts the hem for a floating look.
struct Ghost: Shape {
    var wave: CGFloat = 0
    var animatableData: CGFloat { get { wave } set { wave = newValue } }
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + w * 0.5))
        p.addArc(center: CGPoint(x: r.midX, y: r.minY + w * 0.5), radius: w / 2, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - h * 0.1))
        let bumps = 4
        for i in 0..<bumps {
            let x0 = r.maxX - w * CGFloat(i) / CGFloat(bumps)
            let x1 = r.maxX - w * CGFloat(i + 1) / CGFloat(bumps)
            let dip = h * (0.1 + 0.05 * sin(wave + CGFloat(i)))
            p.addQuadCurve(to: CGPoint(x: x1, y: r.maxY - h * 0.1), control: CGPoint(x: (x0 + x1) / 2, y: r.maxY - h * 0.1 + dip * (i % 2 == 0 ? 1 : -0.4)))
        }
        p.closeSubpath()
        return p
    }
}

/// A heart.
struct HeartShape: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.minX, y: r.minY + h * 0.32),
                   control1: CGPoint(x: r.midX - w * 0.1, y: r.maxY - h * 0.12),
                   control2: CGPoint(x: r.minX, y: r.minY + h * 0.62))
        p.addArc(center: CGPoint(x: r.minX + w * 0.25, y: r.minY + h * 0.28), radius: w * 0.25,
                 startAngle: .degrees(170), endAngle: .degrees(0), clockwise: false)
        p.addArc(center: CGPoint(x: r.maxX - w * 0.25, y: r.minY + h * 0.28), radius: w * 0.25,
                 startAngle: .degrees(180), endAngle: .degrees(10), clockwise: false)
        p.addCurve(to: CGPoint(x: r.midX, y: r.maxY),
                   control1: CGPoint(x: r.maxX, y: r.minY + h * 0.62),
                   control2: CGPoint(x: r.midX + w * 0.1, y: r.maxY - h * 0.12))
        p.closeSubpath()
        return p
    }
}

/// A cute skull: round cranium, small jaw, eye holes and a nose.
struct CuteSkull: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        p.addEllipse(in: CGRect(x: r.minX, y: r.minY, width: w, height: h * 0.78))
        p.addRoundedRect(in: CGRect(x: r.minX + w * 0.22, y: r.minY + h * 0.6, width: w * 0.56, height: h * 0.4),
                         cornerSize: CGSize(width: w * 0.12, height: w * 0.12))
        return p
    }
    /// Eye holes and nose, to be cut out (fill with the background or use even-odd).
    static func face(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        var p = Path()
        p.addEllipse(in: CGRect(x: r.minX + w * 0.17, y: r.minY + h * 0.33, width: w * 0.24, height: h * 0.24))
        p.addEllipse(in: CGRect(x: r.maxX - w * 0.41, y: r.minY + h * 0.33, width: w * 0.24, height: h * 0.24))
        p.move(to: CGPoint(x: r.midX, y: r.minY + h * 0.6))
        p.addLine(to: CGPoint(x: r.midX - w * 0.06, y: r.minY + h * 0.7))
        p.addLine(to: CGPoint(x: r.midX + w * 0.06, y: r.minY + h * 0.7))
        p.closeSubpath()
        return p
    }
}

/// A four-pointed twinkle star.
struct TwinkleStar: Shape {
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), a = r.width / 2, b = r.width * 0.12
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - a))
        p.addQuadCurve(to: CGPoint(x: c.x + a, y: c.y), control: CGPoint(x: c.x + b, y: c.y - b))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + a), control: CGPoint(x: c.x + b, y: c.y + b))
        p.addQuadCurve(to: CGPoint(x: c.x - a, y: c.y), control: CGPoint(x: c.x - b, y: c.y + b))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - a), control: CGPoint(x: c.x - b, y: c.y - b))
        return p
    }
}

/// A corner cobweb (radial threads plus sagging rings), anchored at the top-left of its rect.
struct Cobweb: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let o = CGPoint(x: r.minX, y: r.minY), len = min(r.width, r.height)
        let angles: [Double] = [0, 18, 36, 54, 72, 90]
        for a in angles {
            let rad = a * .pi / 180
            p.move(to: o)
            p.addLine(to: CGPoint(x: o.x + cos(rad) * len, y: o.y + sin(rad) * len))
        }
        for ring in 1...4 {
            let d = len * CGFloat(ring) / 4.6
            for i in 0..<(angles.count - 1) {
                let a0 = angles[i] * .pi / 180, a1 = angles[i + 1] * .pi / 180, am = (a0 + a1) / 2
                let p0 = CGPoint(x: o.x + cos(a0) * d, y: o.y + sin(a0) * d)
                let p1 = CGPoint(x: o.x + cos(a1) * d, y: o.y + sin(a1) * d)
                let sag = CGPoint(x: o.x + cos(am) * d * 0.86, y: o.y + sin(am) * d * 0.86)
                if i == 0 { p.move(to: p0) }
                p.addQuadCurve(to: p1, control: sag)
            }
        }
        return p
    }
}

/// A rose window: a ring of petals around a centre, for framing a round avatar.
struct RoseWindow: View {
    var color: Color
    var lineWidth: CGFloat = 1.2
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height), c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            ZStack {
                Circle().stroke(color, lineWidth: lineWidth * 1.6)
                Circle().inset(by: s * 0.06).stroke(color.opacity(0.6), lineWidth: lineWidth)
                ForEach(0..<12, id: \.self) { i in
                    PointedArch(shoulder: 0.5)
                        .stroke(color.opacity(0.75), lineWidth: lineWidth)
                        .frame(width: s * 0.11, height: s * 0.16)
                        .position(x: c.x, y: c.y - s * 0.43)
                        .rotationEffect(.degrees(Double(i) * 30))
                }
            }
        }
    }
}

/// Two eyes that blink now and then (the cute play button). `open` 0...1.
struct BlinkingEyes: View {
    var color: Color = .black
    var open: CGFloat = 1
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            HStack(spacing: w * 0.22) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule().fill(color).frame(width: w * 0.2, height: max(h * 0.06, h * 0.5 * open))
                }
            }
            .frame(width: w, height: h)
        }
    }
}

/// A heart with a stitched seam down the middle (cute "like").
struct StitchedHeart: View {
    var color: Color
    var stitch: Color = .black.opacity(0.55)
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                HeartShape().fill(color)
                Path { p in
                    p.move(to: CGPoint(x: w * 0.5, y: h * 0.24))
                    p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.86))
                    for i in 0..<4 {
                        let y = h * (0.32 + CGFloat(i) * 0.14)
                        p.move(to: CGPoint(x: w * 0.42, y: y)); p.addLine(to: CGPoint(x: w * 0.58, y: y))
                    }
                }
                .stroke(stitch, style: StrokeStyle(lineWidth: max(1, w * 0.04), lineCap: .round))
            }
        }
    }
}

// MARK: - Black-and-white gothic set (black metal / cracktro / sigil style; original drawings)

enum Thorn {
    /// A tapered, curved spike along a quadratic curve from `a` (thick end) to `tip`, in unit space.
    static func spike(_ a: CGPoint, _ c: CGPoint, _ tip: CGPoint, width: CGFloat, in r: CGRect) -> Path {
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height) }
        let n = 14
        var left: [CGPoint] = [], right: [CGPoint] = []
        let wpx = width * min(r.width, r.height)
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), u = 1 - t
            let p = CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * tip.x, y: u * u * a.y + 2 * u * t * c.y + t * t * tip.y)
            let d = CGPoint(x: 2 * u * (c.x - a.x) + 2 * t * (tip.x - c.x), y: 2 * u * (c.y - a.y) + 2 * t * (tip.y - c.y))
            let len = max(0.0001, sqrt(d.x * d.x + d.y * d.y))
            let nrm = CGPoint(x: -d.y / len, y: d.x / len)
            let half = wpx / 2 * pow(1 - t, 0.85)
            let q = m(p)
            left.append(CGPoint(x: q.x + nrm.x * half, y: q.y + nrm.y * half))
            right.append(CGPoint(x: q.x - nrm.x * half, y: q.y - nrm.y * half))
        }
        var path = Path()
        path.addLines(left + right.reversed())
        path.closeSubpath()
        return path
    }

    typealias Spec = (CGPoint, CGPoint, CGPoint, CGFloat)

    static func shape(_ specs: [Spec], mirror: (CGPoint) -> CGPoint, in r: CGRect) -> Path {
        var p = Path()
        for s in specs {
            p.addPath(spike(s.0, s.1, s.2, width: s.3, in: r))
            p.addPath(spike(mirror(s.0), mirror(s.1), mirror(s.2), width: s.3, in: r))
        }
        return p
    }
}

/// A symmetric spiky "sigil" flourish (for headers and dividers).
struct SigilOrnament: Shape {
    func path(in r: CGRect) -> Path {
        let side: [Thorn.Spec] = [
            (CGPoint(x: 0.48, y: 0.58), CGPoint(x: 0.16, y: 0.66), CGPoint(x: 0.03, y: 0.22), 0.085),
            (CGPoint(x: 0.47, y: 0.64), CGPoint(x: 0.25, y: 0.86), CGPoint(x: 0.06, y: 0.92), 0.06),
            (CGPoint(x: 0.24, y: 0.62), CGPoint(x: 0.2, y: 0.46), CGPoint(x: 0.3, y: 0.3), 0.035),
            (CGPoint(x: 0.13, y: 0.48), CGPoint(x: 0.04, y: 0.46), CGPoint(x: 0.0, y: 0.56), 0.03),
            (CGPoint(x: 0.3, y: 0.76), CGPoint(x: 0.3, y: 0.9), CGPoint(x: 0.38, y: 0.99), 0.03),
            (CGPoint(x: 0.4, y: 0.52), CGPoint(x: 0.38, y: 0.32), CGPoint(x: 0.44, y: 0.16), 0.03),
        ]
        var p = Thorn.shape(side, mirror: { CGPoint(x: 1 - $0.x, y: $0.y) }, in: r)
        p.addPath(Thorn.spike(CGPoint(x: 0.5, y: 0.62), CGPoint(x: 0.49, y: 0.3), CGPoint(x: 0.5, y: 0.0), width: 0.1, in: r))
        p.addPath(Thorn.spike(CGPoint(x: 0.5, y: 0.58), CGPoint(x: 0.51, y: 0.8), CGPoint(x: 0.5, y: 1.0), width: 0.07, in: r))
        let c = CGPoint(x: r.minX + r.width * 0.5, y: r.minY + r.height * 0.6), d = min(r.width, r.height) * 0.07
        p.move(to: CGPoint(x: c.x, y: c.y - d)); p.addLine(to: CGPoint(x: c.x + d, y: c.y))
        p.addLine(to: CGPoint(x: c.x, y: c.y + d)); p.addLine(to: CGPoint(x: c.x - d, y: c.y)); p.closeSubpath()
        return p
    }
}

/// Thorns growing out of the top-left corner of the rect (rotate or flip it for other corners).
struct CornerThorns: Shape {
    func path(in r: CGRect) -> Path {
        let half: [Thorn.Spec] = [
            (CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.03), CGPoint(x: 1.0, y: 0.14), 0.07),
            (CGPoint(x: 0.42, y: 0.05), CGPoint(x: 0.5, y: 0.14), CGPoint(x: 0.4, y: 0.3), 0.03),
            (CGPoint(x: 0.66, y: 0.09), CGPoint(x: 0.74, y: 0.02), CGPoint(x: 0.86, y: 0.01), 0.025),
            (CGPoint(x: 0.3, y: 0.28), CGPoint(x: 0.46, y: 0.22), CGPoint(x: 0.62, y: 0.27), 0.022),
        ]
        var p = Thorn.shape(half, mirror: { CGPoint(x: $0.y, y: $0.x) }, in: r)
        p.addPath(Thorn.spike(CGPoint(x: 0, y: 0), CGPoint(x: 0.34, y: 0.26), CGPoint(x: 0.6, y: 0.6), width: 0.08, in: r))
        return p
    }
}

/// An iron cross (cross pattée): arms widen towards the ends, with curved sides.
struct IronCross: Shape {
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), s = min(r.width, r.height) / 2
        var p = Path()
        for k in 0..<4 {
            let a = CGFloat(k) * .pi / 2
            func pt(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
                CGPoint(x: c.x + cos(a) * along * s - sin(a) * across * s, y: c.y + sin(a) * along * s + cos(a) * across * s)
            }
            p.move(to: pt(0, -0.1))
            p.addQuadCurve(to: pt(1, -0.42), control: pt(0.62, -0.12))
            p.addLine(to: pt(0.9, 0))
            p.addLine(to: pt(1, 0.42))
            p.addQuadCurve(to: pt(0, 0.1), control: pt(0.62, 0.12))
            p.closeSubpath()
        }
        return p
    }
}

/// A cross fleury: each arm ends in three petals.
struct FleuryCross: Shape {
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), s = min(r.width, r.height) / 2
        var p = Path()
        p.addEllipse(in: CGRect(x: c.x - s * 0.16, y: c.y - s * 0.16, width: s * 0.32, height: s * 0.32))
        for k in 0..<4 {
            let a = CGFloat(k) * .pi / 2
            func pt(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
                CGPoint(x: c.x + cos(a) * along * s - sin(a) * across * s, y: c.y + sin(a) * along * s + cos(a) * across * s)
            }
            // arm
            p.move(to: pt(0.1, -0.07)); p.addLine(to: pt(0.62, -0.07)); p.addLine(to: pt(0.62, 0.07)); p.addLine(to: pt(0.1, 0.07)); p.closeSubpath()
            // middle petal
            p.move(to: pt(0.58, -0.1)); p.addQuadCurve(to: pt(1.0, 0), control: pt(0.86, -0.16))
            p.addQuadCurve(to: pt(0.58, 0.1), control: pt(0.86, 0.16)); p.closeSubpath()
            // side petals curling outwards
            for sgn: CGFloat in [-1, 1] {
                p.move(to: pt(0.6, 0.05 * sgn)); p.addQuadCurve(to: pt(0.86, 0.36 * sgn), control: pt(0.62, 0.34 * sgn))
                p.addQuadCurve(to: pt(0.74, 0.12 * sgn), control: pt(0.92, 0.18 * sgn)); p.closeSubpath()
            }
        }
        return p
    }
}

/// A Latin cross cut like a razor blade: stepped outline and a slotted centre line (even-odd fill).
struct RazorCross: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        func R(_ x: CGFloat, _ y: CGFloat, _ ww: CGFloat, _ hh: CGFloat) -> CGRect { CGRect(x: r.minX + x * w, y: r.minY + y * h, width: ww * w, height: hh * h) }
        var p = Path()
        p.addRect(R(0.36, 0.0, 0.28, 1.0))
        p.addRect(R(0.05, 0.2, 0.9, 0.24))
        p.addRect(R(0.31, 0.04, 0.38, 0.06)); p.addRect(R(0.31, 0.9, 0.38, 0.06))
        p.addRect(R(0.0, 0.25, 0.06, 0.14)); p.addRect(R(0.94, 0.25, 0.06, 0.14))
        var slot = Path()
        slot.addRect(R(0.485, 0.06, 0.03, 0.88)); slot.addRect(R(0.1, 0.31, 0.8, 0.025))
        for y in stride(from: 0.5, through: 0.85, by: 0.12) { slot.addEllipse(in: R(0.455, y, 0.09, 0.05)) }
        slot.addEllipse(in: R(0.2, 0.295, 0.06, 0.055)); slot.addEllipse(in: R(0.74, 0.295, 0.06, 0.055))
        p.addPath(slot)
        return p
    }
}

/// A skull with spikes radiating around it (fill with even-odd for the eye holes).
struct SpikySkull: Shape {
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY), s = min(r.width, r.height) / 2
        var p = Path()
        for i in 0..<16 {
            let a = CGFloat(i) / 16 * 2 * .pi + 0.1
            let len: CGFloat = i % 2 == 0 ? 1.0 : 0.82
            let base = s * 0.5, half: CGFloat = 0.07
            p.move(to: CGPoint(x: c.x + cos(a - half) * base, y: c.y + sin(a - half) * base))
            p.addLine(to: CGPoint(x: c.x + cos(a) * s * len, y: c.y + sin(a) * s * len))
            p.addLine(to: CGPoint(x: c.x + cos(a + half) * base, y: c.y + sin(a + half) * base))
            p.closeSubpath()
        }
        let skull = CGRect(x: c.x - s * 0.52, y: c.y - s * 0.6, width: s * 1.04, height: s * 1.15)
        p.addPath(CuteSkull().path(in: skull))
        p.addPath(CuteSkull.face(in: skull))
        return p
    }
}
