import SwiftUI

// Drawings for the Y2K and Glitchcore presets (stage 19). All drawn here from simple curves;
// nothing is copied from the user's reference pictures.

// MARK: - Y2K

/// A four-pointed sparkle ✦ with thin concave sides.
struct Sparkle: Shape {
    var pinch: CGFloat = 0.18      // how thin the waist is (0 = a diamond)
    func path(in r: CGRect) -> Path {
        let c = CGPoint(x: r.midX, y: r.midY)
        let rx = r.width / 2, ry = r.height / 2
        let k = pinch
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: c.y), control: CGPoint(x: c.x + rx * k, y: c.y - ry * k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: r.maxY), control: CGPoint(x: c.x + rx * k, y: c.y + ry * k))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: c.y), control: CGPoint(x: c.x - rx * k, y: c.y + ry * k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: r.minY), control: CGPoint(x: c.x - rx * k, y: c.y - ry * k))
        p.closeSubpath()
        return p
    }
}

/// A liquid-chrome drop: a squashed ellipse that reflects a sky above and grass below, with a white glint.
struct ChromeBlob: View {
    var tilt: Double = -8
    var body: some View {
        ZStack {
            Ellipse().fill(LinearGradient(stops: [
                .init(color: Color(hex: 0xf4f8ff), location: 0),
                .init(color: Color(hex: 0x8fb4ea), location: 0.38),
                .init(color: Color(hex: 0x1f3f8a), location: 0.52),
                .init(color: Color(hex: 0xc9d6ea), location: 0.62),
                .init(color: Color(hex: 0x6f86ad), location: 1),
            ], startPoint: .top, endPoint: .bottom))
            GeometryReader { g in
                Ellipse().fill(Color.white.opacity(0.85))
                    .frame(width: g.size.width * 0.34, height: g.size.height * 0.16)
                    .position(x: g.size.width * 0.36, y: g.size.height * 0.2)
                    .blur(radius: 0.6)
            }
            Ellipse().stroke(Color(hex: 0x0b3a9e).opacity(0.35), lineWidth: 1)
        }
        .rotationEffect(.degrees(tilt))
    }
}

/// A butterfly seen from above: four rounded wings and a thin body.
struct Butterfly: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, cx = r.midX
        var p = Path()
        // upper wings
        p.addEllipse(in: CGRect(x: r.minX + w * 0.02, y: r.minY + h * 0.02, width: w * 0.46, height: h * 0.56))
        p.addEllipse(in: CGRect(x: cx + w * 0.02, y: r.minY + h * 0.02, width: w * 0.46, height: h * 0.56))
        // lower wings
        p.addEllipse(in: CGRect(x: r.minX + w * 0.12, y: r.minY + h * 0.48, width: w * 0.34, height: h * 0.44))
        p.addEllipse(in: CGRect(x: cx + w * 0.04, y: r.minY + h * 0.48, width: w * 0.34, height: h * 0.44))
        // body
        p.addRoundedRect(in: CGRect(x: cx - w * 0.035, y: r.minY + h * 0.12, width: w * 0.07, height: h * 0.8),
                         cornerSize: CGSize(width: w * 0.035, height: w * 0.035))
        return p
    }
}

/// A thin tilted ring like Saturn's, drawn as an open ellipse.
struct OrbitRing: Shape {
    func path(in r: CGRect) -> Path { Path(ellipseIn: r) }
}

/// A frame like a window of an early-2000s desktop: a glossy blue title bar with three square buttons.
/// Generic: no logos, no real system's artwork.
struct Y2KWindowFrame<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Sparkle().fill(Color.white).frame(width: 12, height: 12)
                Text(title).font(.custom("Tahoma", size: 13).weight(.bold)).foregroundStyle(.white)
                    .shadow(color: Color(hex: 0x0b2a7a), radius: 0, x: 1, y: 1)
                Spacer()
                ForEach(0..<3, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3).fill(i == 2 ? Color(hex: 0xe0533d) : Color(hex: 0x3b72e8))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.9), lineWidth: 1))
                        .overlay(Group {
                            switch i {
                            case 0: Rectangle().fill(.white).frame(width: 7, height: 2).offset(y: 3)
                            case 1: Rectangle().stroke(.white, lineWidth: 1.5).frame(width: 8, height: 7)
                            default: Text("×").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white).offset(y: -1)
                            }
                        })
                        .frame(width: 18, height: 18)
                }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(LinearGradient(stops: [
                .init(color: Color(hex: 0x5c8ff2), location: 0),
                .init(color: Color(hex: 0x1f4fd8), location: 0.45),
                .init(color: Color(hex: 0x1440b8), location: 0.55),
                .init(color: Color(hex: 0x2a5ee0), location: 1),
            ], startPoint: .top, endPoint: .bottom))
            content
        }
    }
}

/// Glossy aqua plastic: the fill of Y2K buttons and selected items (a gradient plus a white shine on the top half).
struct AquaGloss: View {
    var color: Color
    var radius: CGFloat? = nil          // nil = capsule
    var pressed = false

    var body: some View {
        let shape = radius.map { AnyShape(RoundedRectangle(cornerRadius: $0, style: .continuous)) } ?? AnyShape(Capsule())
        ZStack {
            shape.fill(LinearGradient(colors: [color.opacity(pressed ? 0.95 : 0.78), color], startPoint: .top, endPoint: .bottom))
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.75), Color.white.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                .padding(.horizontal, 6).padding(.top, 2)
                .mask(VStack(spacing: 0) { Rectangle(); Color.clear }.padding(.horizontal, 0))
                .opacity(0.9)
            shape.stroke(Color(hex: 0x0b3a9e).opacity(0.55), lineWidth: 1)
        }
        .shadow(color: color.opacity(0.35), radius: 6, y: 3)
    }
}

// MARK: - Glitchcore

/// The biohazard sign (a public warning symbol): three lobes with holes and a broken ring.
struct BiohazardMark: View {
    var color: Color
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2 + s * 0.04)
                var lobes = Path()
                var holes = Path()
                for k in 0..<3 {
                    let a = (Double(k) * 120 - 90) * .pi / 180
                    let oc = CGPoint(x: c.x + cos(a) * s * 0.2, y: c.y + sin(a) * s * 0.2)
                    lobes.addEllipse(in: CGRect(x: oc.x - s * 0.24, y: oc.y - s * 0.24, width: s * 0.48, height: s * 0.48))
                    let hc = CGPoint(x: c.x + cos(a) * s * 0.27, y: c.y + sin(a) * s * 0.27)
                    holes.addEllipse(in: CGRect(x: hc.x - s * 0.16, y: hc.y - s * 0.16, width: s * 0.32, height: s * 0.32))
                }
                ctx.fill(lobes, with: .color(color))
                ctx.blendMode = .destinationOut
                ctx.fill(holes, with: .color(.black))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - s * 0.07, y: c.y - s * 0.07, width: s * 0.14, height: s * 0.14)), with: .color(.black))
                // gaps where the ring would cross the lobes
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - s * 0.33, y: c.y - s * 0.33, width: s * 0.66, height: s * 0.66)),
                           with: .color(.black), lineWidth: s * 0.05)
                ctx.blendMode = .normal
                // the ring itself, broken by the lobes' holes
                ctx.stroke(Path { p in
                    for k in 0..<3 {
                        let a0 = (Double(k) * 120 - 90 + 30) * .pi / 180, a1 = (Double(k) * 120 - 90 + 90) * .pi / 180
                        p.move(to: CGPoint(x: c.x + cos(a0) * s * 0.3, y: c.y + sin(a0) * s * 0.3))
                        p.addArc(center: c, radius: s * 0.3, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
                    }
                }, with: .color(color), lineWidth: s * 0.045)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A symmetric "tribal" flourish of hooked spikes for the corners (drawn once, filled).
struct TribalCorner: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * w, y: r.minY + y * h) }
        var p = Path()
        // a long hooked blade along the top edge
        p.move(to: pt(0, 0.02))
        p.addCurve(to: pt(0.95, 0.06), control1: pt(0.35, 0.0), control2: pt(0.7, 0.0))
        p.addCurve(to: pt(0.5, 0.12), control1: pt(0.75, 0.1), control2: pt(0.6, 0.1))
        p.addCurve(to: pt(0.62, 0.3), control1: pt(0.44, 0.16), control2: pt(0.5, 0.26))
        p.addCurve(to: pt(0.3, 0.2), control1: pt(0.45, 0.3), control2: pt(0.36, 0.26))
        p.addCurve(to: pt(0.06, 0.5), control1: pt(0.18, 0.28), control2: pt(0.1, 0.38))
        p.addCurve(to: pt(0.3, 0.62), control1: pt(0.1, 0.56), control2: pt(0.2, 0.62))
        p.addCurve(to: pt(0.12, 0.5), control1: pt(0.26, 0.6), control2: pt(0.16, 0.5))
        p.addCurve(to: pt(0.06, 0.95), control1: pt(0.1, 0.6), control2: pt(0.1, 0.75))
        p.addCurve(to: pt(0.02, 0), control1: pt(0, 0.7), control2: pt(0, 0.35))
        p.closeSubpath()
        // a small spike in the middle
        p.move(to: pt(0.18, 0.18))
        p.addCurve(to: pt(0.4, 0.42), control1: pt(0.26, 0.2), control2: pt(0.36, 0.3))
        p.addCurve(to: pt(0.18, 0.18), control1: pt(0.28, 0.38), control2: pt(0.2, 0.28))
        p.closeSubpath()
        return p
    }
}

/// A black hood with two square pixel eyes (the Glitchcore mark). An original drawing.
struct HoodEyes: View {
    var eye: Color = Color(white: 0.85)
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                Path { p in
                    p.move(to: CGPoint(x: s * 0.5, y: s * 0.04))
                    p.addCurve(to: CGPoint(x: s * 0.96, y: s * 0.96), control1: CGPoint(x: s * 0.9, y: s * 0.06), control2: CGPoint(x: s * 0.98, y: s * 0.5))
                    p.addLine(to: CGPoint(x: s * 0.04, y: s * 0.96))
                    p.addCurve(to: CGPoint(x: s * 0.5, y: s * 0.04), control1: CGPoint(x: s * 0.02, y: s * 0.5), control2: CGPoint(x: s * 0.1, y: s * 0.06))
                }
                .fill(Color(hex: 0x1d1424))
                Ellipse().fill(Color.black).frame(width: s * 0.58, height: s * 0.62).offset(y: s * 0.12)
                HStack(spacing: s * 0.12) {
                    Rectangle().fill(eye).frame(width: s * 0.1, height: s * 0.12)
                    Rectangle().fill(eye).frame(width: s * 0.1, height: s * 0.12)
                }
                .offset(y: s * 0.06)
            }
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Page titles

/// A fixed page title in the preset's style. Y2K: heavy italic white letters with a navy outline and
/// sparkles either side. Glitchcore: green and violet copies split apart behind the white title, with a neon glow.
/// Other presets: plain text in their title font.
struct PageTitle: View {
    let text: String
    var size: CGFloat = 42

    var body: some View {
        switch SQDesign.preset {
        case .y2k:
            HStack(spacing: 12) {
                Sparkle().fill(Palette.ornament).frame(width: size * 0.5, height: size * 0.6)
                outlined
                Sparkle().fill(Palette.ornament).frame(width: size * 0.5, height: size * 0.6)
            }
        case .glitch:
            let base = Text(text).font(.sqTitle(size)).tracking(1).lineLimit(1)
            ZStack {
                base.foregroundStyle(Color(hex: 0xb026ff)).offset(x: -3, y: 1)
                base.foregroundStyle(Color(hex: 0x39ff6a)).offset(x: 3, y: -1)
                base.foregroundStyle(Palette.textPrimary)
            }
            .shadow(color: Color(hex: 0xb026ff).opacity(0.7), radius: 12)
        default:
            Text(text).font(.sqTitle(size)).foregroundStyle(Palette.textPrimary)
        }
    }

    /// White letters, a thick navy outline (eight shifted copies), slanted like the references.
    private var outlined: some View {
        let t = Text(text).font(.sqTitle(size)).lineLimit(1)
        let d: CGFloat = max(2, size / 16)
        return ZStack {
            ForEach(0..<8, id: \.self) { i in
                let a = Double(i) * .pi / 4
                t.foregroundStyle(Palette.ornament).offset(x: cos(a) * d, y: sin(a) * d)
            }
            t.foregroundStyle(LinearGradient(colors: [.white, Color(hex: 0xdfe9ff), .white], startPoint: .top, endPoint: .bottom))
        }
        .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.18, d: 1, tx: size * 0.1, ty: 0))
        .padding(.horizontal, d)
    }
}

/// The small caption over a page title in Y2K ("✦ КАТАЛОГ") and Glitchcore (">> КАТАЛОГ_").
struct PresetKicker: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        switch SQDesign.preset {
        case .glitch:
            Text(">> " + text.uppercased() + "_").font(.sqLabel(11.5, .bold)).tracking(1.5).foregroundStyle(Palette.defaultAccent)
        default:
            Text("✦ " + text.uppercased() + " ✦").font(.sqLabel(11.5, .bold)).tracking(2).foregroundStyle(Palette.ornament)
        }
    }
}

/// A glossy plastic shine over a Y2K cover: a soft white arc over the top half.
struct GlossShine: View {
    var body: some View {
        GeometryReader { g in
            Ellipse()
                .fill(LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.04)], startPoint: .top, endPoint: .bottom))
                .frame(width: g.size.width * 1.5, height: g.size.height * 0.9)
                .position(x: g.size.width * 0.5, y: -g.size.height * 0.02)
        }
        .allowsHitTesting(false)
    }
}
