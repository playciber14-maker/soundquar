import AppKit
import SwiftUI

/// Ten numbers that can glide from one preset to another.
struct Gains: VectorArithmetic {
    var v: [Double]
    static var zero: Gains { Gains(v: []) }
    private static func each(_ a: Gains, _ b: Gains, _ f: (Double, Double) -> Double) -> Gains {
        Gains(v: (0..<max(a.v.count, b.v.count)).map { f($0 < a.v.count ? a.v[$0] : 0, $0 < b.v.count ? b.v[$0] : 0) })
    }
    static func + (a: Gains, b: Gains) -> Gains { each(a, b, +) }
    static func - (a: Gains, b: Gains) -> Gains { each(a, b, -) }
    mutating func scale(by k: Double) { v = v.map { $0 * k } }
    var magnitudeSquared: Double { v.reduce(0) { $0 + $1 * $1 } }
}

/// Where things are on the board: ten columns an octave apart, 0 dB in the middle.
struct BoardPlan: Equatable {
    let size: CGSize
    /// Room above and below the outermost place of a handle.
    static let edge: CGFloat = 14
    var column: CGFloat { size.width / CGFloat(Equalizer.bands.count) }
    func x(_ band: Int) -> CGFloat { (CGFloat(band) + 0.5) * column }
    func x(hz: Double) -> CGFloat { (CGFloat(log2(hz / Equalizer.bands[0])) + 0.5) * column }
    func y(_ db: Double) -> CGFloat { size.height / 2 - CGFloat(db / Equalizer.most) * (size.height / 2 - Self.edge) }
    func gain(_ y: CGFloat) -> Double { Double((size.height / 2 - y) / max(1, size.height / 2 - Self.edge)) * Equalizer.most }

    /// The sound's real curve for these sliders, from 22 Hz to 20 kHz. It goes through every handle.
    func curve(_ gains: [Double], step: CGFloat = 5) -> [CGPoint] {
        guard gains.count == Equalizer.bands.count else { return [] }
        let x = Equalizer.solve(gains), all = x.indices.map { Equalizer.section($0, x[$0], rate: 44100) }, n = max(2, Int(size.width / step))
        return (0...n).map { i in
            let at = CGFloat(i) / CGFloat(n) * size.width, hz = min(20_000, Equalizer.bands[0] * pow(2, Double(at / column) - 0.5))
            let db = x.allSatisfy({ $0 == 0 }) ? 0 : all.reduce(0) { $0 + Equalizer.lift($1, at: hz, rate: 44100) }
            return CGPoint(x: at, y: min(size.height - 2, max(2, y(db))))
        }
    }
}

/// What a pressed mouse does to one slider: it goes with the hand; taken by its handle it does not jump; a second quick press puts it to 0.
struct BoardHand: Equatable {
    let band: Int
    /// From the hand to the middle of the handle; nil: this press has done its work (the slider went to 0).
    private(set) var off: CGFloat?
    private static let reach: CGFloat = 11, sticky = 0.4

    init(band: Int, at y: CGFloat, gain: Double, clicks: Int, plan: BoardPlan) {
        self.band = band
        let away = plan.y(gain) - y
        off = clicks >= 2 ? nil : abs(away) <= Self.reach ? away : 0
    }
    /// The value for a hand at `y`. Near 0 it holds on to 0.
    func value(_ y: CGFloat, plan: BoardPlan) -> Double {
        guard let off else { return 0 }
        let v = plan.gain(y + off)
        return abs(v) < Self.sticky ? 0 : min(Equalizer.most, max(-Equalizer.most, v))
    }
}

/// The ten sliders. A press anywhere in a column takes its slider there, two presses put it to 0; arrows move the chosen one.
struct EqualizerBoard: View {
    let gains: [Double]
    let on: Bool
    let accent: Color
    /// band, value (nil: as it is), whether the hand has let go
    let move: (Int, Double?, Bool) -> Void
    @EnvironmentObject private var motion: MotionGate
    @State private var hover: Int?
    @State private var held: BoardHand?
    @FocusState private var focus: Int?
    /// The chosen slider is only marked when the keyboard chose it.
    @State private var keyed = false

    var body: some View {
        let film = SQDesign.look == .ribs
        VStack(spacing: 2) {
            row { i in
                let g = gains[i], lit = held?.band == i || hover == i || keyed && focus == i
                Text(Self.text(g)).font(film ? .fira(15, bold: lit) : .sqMono(10.5)).monospacedDigit()
                    .foregroundStyle(lit ? EqualizerInk.text : g == 0 ? EqualizerInk.faint : EqualizerInk.soft)
            }
            GeometryReader { geo in
                let plan = BoardPlan(size: geo.size)
                ZStack(alignment: .topLeading) {
                    BoardGround(plan: plan)
                    BoardDrawing(g: Gains(v: gains), plan: plan, on: on, held: held?.band, hover: held == nil ? hover ?? (keyed ? focus : nil) : nil, focus: keyed ? focus : nil, accent: accent)
                        .animation(!motion.running ? nil : held == nil ? .spring(response: 0.42, dampingFraction: 0.72) : .interactiveSpring(response: 0.11, dampingFraction: 0.86), value: gains)
                    HStack(spacing: 0) { ForEach(0..<gains.count, id: \.self) { i in column(i, plan) } }
                }
            }
            row { i in
                Text(Equalizer.labels[i]).font(film ? .fira(15) : SQDesign.look == .gothic ? .custom("Menlo", size: 10.5) : .sq(11)).foregroundStyle(EqualizerInk.soft)
            }
        }
        .onChange(of: focus) { _, _ in keyed = NSApp.currentEvent?.type == .keyDown }
        .accessibilityElement(children: .contain).accessibilityLabel("Ползунки эквалайзера")
    }

    static func text(_ g: Double) -> String {
        if g == 0 { return "0" }
        let a = abs(g), s = a == a.rounded() ? String(Int(a)) : String(format: "%.1f", a).replacingOccurrences(of: ".", with: ",")
        return (g > 0 ? "+" : "−") + s
    }

    private func row<C: View>(@ViewBuilder _ one: @escaping (Int) -> C) -> some View {
        HStack(spacing: 0) { ForEach(0..<gains.count, id: \.self) { i in one(i).lineLimit(1).frame(maxWidth: .infinity) } }.frame(height: 16).accessibilityHidden(true)
    }

    private func column(_ i: Int, _ plan: BoardPlan) -> some View {
        Rectangle().fill(Color.clear).frame(width: plan.column, height: plan.size.height).contentShape(Rectangle())
            .onHover { inside in if inside { hover = i } else if hover == i { hover = nil } }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let h = held ?? BoardHand(band: i, at: g.startLocation.y, gain: gains[i], clicks: NSApp.currentEvent?.clickCount ?? 1, plan: plan)
                    if held == nil { held = h; keyed = false }
                    move(i, h.value(g.location.y, plan: plan), false)
                }
                .onEnded { _ in held = nil; move(i, nil, true) })
            .focusable()
            .focused($focus, equals: i)
            .focusEffectDisabled()
            .onMoveCommand { d in
                keyed = true
                switch d {
                case .up: move(i, gains[i] + Equalizer.step, true)
                case .down: move(i, gains[i] - Equalizer.step, true)
                case .left: focus = max(0, i - 1)
                case .right: focus = min(gains.count - 1, i + 1)
                @unknown default: break
                }
            }
            .accessibilityRepresentation {
                Slider(value: Binding(get: { gains[i] }, set: { move(i, $0, true) }), in: -Equalizer.most...Equalizer.most, step: Equalizer.step) { Text(Self.spoken(i)) }
                    .accessibilityValue("\(Self.text(gains[i])) дБ")
            }
            .help("\(Self.spoken(i)). Двойной щелчок ставит на 0")
    }

    static func spoken(_ i: Int) -> String {
        let hz = Equalizer.bands[i]
        return hz >= 1000 ? "\(Int(hz / 1000)) кГц" : "\(Int(hz)) Гц"
    }
}

/// The colours of the panel: on film in "На рёбрах", the theme's own elsewhere.
enum EqualizerInk {
    static var film: Bool { SQDesign.look == .ribs }
    static var text: Color { film ? Color(hex: RibsColor.onFilm) : Palette.textPrimary }
    static var soft: Color { film ? Color(hex: RibsColor.onFilmSoft) : Palette.textSecondary }
    static var faint: Color { film ? Color(hex: RibsColor.onFilmSoft, opacity: 0.6) : Palette.textMuted }
    static var line: Color { film ? Color(hex: 0x8fb2c4, opacity: 0.2) : Palette.ink.opacity(SQDesign.tokens.light ? 0.14 : 0.13) }
}

/// The rails of the sliders and the line of 0 dB: they never move.
private struct BoardGround: View {
    let plan: BoardPlan
    var body: some View {
        let top = plan.y(Equalizer.most), low = plan.y(-Equalizer.most), zero = plan.y(0), look = SQDesign.look
        Canvas { c, size in
            for i in Equalizer.bands.indices {
                let x = plan.x(i).rounded() + (look == .cute ? 0 : 0.5)
                switch look {
                case .cute:                                     // stitches
                    for y in stride(from: top, to: low, by: 8) { c.fill(Path(CGRect(x: x - 1, y: y, width: 2, height: 4)), with: .color(Palette.divider)) }
                case .gothic:                                   // a ruler
                    c.stroke(Path { $0.move(to: CGPoint(x: x, y: top)); $0.addLine(to: CGPoint(x: x, y: low)) }, with: .color(EqualizerInk.line), lineWidth: 1)
                    for d in stride(from: -12.0, through: 12, by: 3) { let w: CGFloat = d.truncatingRemainder(dividingBy: 6) == 0 ? 4 : 2; c.fill(Path(CGRect(x: x - w, y: plan.y(d) - 0.5, width: w * 2, height: 1)), with: .color(Color(white: 0.34))) }
                case .y2k:                                      // glass tubes
                    let r = Path(roundedRect: CGRect(x: x - 3, y: top - 4, width: 6, height: low - top + 8), cornerRadius: 3)
                    c.fill(r, with: .color(Color(hex: 0xdcebff))); c.stroke(r, with: .color(Palette.divider), lineWidth: 1)
                default:
                    c.stroke(Path { $0.move(to: CGPoint(x: x, y: top)); $0.addLine(to: CGPoint(x: x, y: low)) }, with: .color(EqualizerInk.line), style: StrokeStyle(lineWidth: look == .ribs ? 1 : 2, lineCap: .round))
                }
            }
            if look != .ribs {
                c.stroke(Path { $0.move(to: CGPoint(x: 0, y: zero)); $0.addLine(to: CGPoint(x: size.width, y: zero)) }, with: .color(EqualizerInk.line.opacity(look == .y2k ? 1 : 0.9)), style: StrokeStyle(lineWidth: 1, dash: look == .gothic ? [1, 3] : [3, 4]))
            } else {
                c.stroke(Path { $0.move(to: CGPoint(x: 0, y: zero)); $0.addLine(to: CGPoint(x: size.width, y: zero)) }, with: .color(EqualizerInk.line), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The curve and the handles on it, drawn anew for every moment of a glide, so the line always goes through the handles.
private struct BoardDrawing: View, Animatable {
    var g: Gains
    let plan: BoardPlan
    let on: Bool
    let held: Int?
    let hover: Int?
    let focus: Int?
    let accent: Color
    var animatableData: Gains { get { g } set { g = newValue } }

    var body: some View {
        let v = g.v.count == Equalizer.bands.count ? g.v : Equalizer.ready[0].gains, points = plan.curve(v)
        ZStack(alignment: .topLeading) {
            line(points).opacity(on ? 1 : 0.35)
            ForEach(v.indices, id: \.self) { i in
                EqualizerHandle(gain: v[i], active: held == i, hover: hover == i, accent: accent)
                    .overlay { if focus == i, held == nil { Circle().stroke(EqualizerInk.text.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).padding(-5) } }
                    .opacity(on ? 1 : 0.55)
                    .position(x: plan.x(i), y: plan.y(v[i]))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func path(_ p: [CGPoint]) -> Path { Path { q in q.addLines(p) } }
    private func under(_ p: [CGPoint]) -> Path {
        Path { q in let z = plan.y(0); q.move(to: CGPoint(x: 0, y: z)); p.forEach { q.addLine(to: $0) }; q.addLine(to: CGPoint(x: plan.size.width, y: z)); q.closeSubpath() }
    }

    @ViewBuilder private func line(_ p: [CGPoint]) -> some View {
        switch SQDesign.look {
        case .gothic:
            path(p).stroke(Color.white, lineWidth: 1)
        case .cute:                                             // a line of pixels
            Canvas { c, _ in
                for q in p { let x = (q.x / 4).rounded() * 4, y = (q.y / 4).rounded() * 4; c.fill(Path(CGRect(x: x, y: y - 2, width: 5, height: 4)), with: .color(Palette.ornament)) }
            }
        case .y2k:
            ZStack {
                under(p).fill(accent.opacity(0.14))
                path(p).stroke(Palette.ornament, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
        case .glitch:
            ZStack {
                path(p).stroke(Palette.accent2, lineWidth: 2).offset(x: -3, y: 1)
                path(p).stroke(Palette.defaultAccent, lineWidth: 2)
            }
        case .ribs:                                             // drawn with the red pencil
            Wax.path(p.enumerated().filter { $0.offset % 3 == 0 || $0.offset == p.count - 1 }.map(\.element), width: 2.6, seed: 17).fill(Color(hex: 0xe2483a))
        case .classic:
            ZStack {
                if !SQDesign.plain { under(p).fill(LinearGradient(colors: [accent.opacity(0.28), accent.opacity(0.06)], startPoint: .top, endPoint: .bottom)) }
                path(p).stroke(SQDesign.plain ? Palette.textSecondary : accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// What the hand takes, in the theme's own way.
struct EqualizerHandle: View {
    let gain: Double
    let active: Bool
    let hover: Bool
    let accent: Color

    var body: some View {
        let lit = active || hover
        switch SQDesign.look {
        case .gothic:                                           // a cross; under the hand it turns inside out
            FleuryCross().fill(active ? Color.black : .white).padding(active ? 4 : 2).frame(width: 24, height: 24)
                .background(Rectangle().fill(active ? Color.white : .black).padding(active ? 0 : 3))
                .overlay { if lit { Rectangle().stroke(Color.white, lineWidth: 1) } }
        case .cute:                                             // a little face that looks where it was pulled
            ZStack {
                PixelRect(step: 3).fill(active ? accent : Color(hex: lit ? 0xff8dbf : 0xffb3d1))
                PixelRect(step: 3).stroke(Palette.ornament, lineWidth: 2)
                HStack(spacing: 4) { ForEach(0..<2, id: \.self) { _ in eye } }
            }
            .frame(width: 26, height: 20)
        case .y2k:
            ZStack {
                Circle().fill(RadialGradient(colors: [Color(hex: 0xa9ccff), accent], center: UnitPoint(x: 0.35, y: 0.25), startRadius: 1, endRadius: 15))
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom)).frame(width: 12, height: 7).offset(y: -4)
                Circle().stroke(Palette.ornament, lineWidth: 1.5)
            }
            .frame(width: lit ? 23 : 20, height: lit ? 23 : 20)
        case .glitch:
            ZStack {
                Rectangle().fill(Palette.accent2).offset(x: lit ? -4 : -2, y: lit ? 2 : 0)
                Rectangle().fill(active ? Color.white : Palette.defaultAccent)
            }
            .frame(width: 20, height: 9)
        case .ribs:                                             // a vertebra; the lamp behind it is lit by the hand
            FilmPicture(["vert"], tint: active ? .red : hover ? .amber : .film, look: .light).frame(width: 48, height: 25.7)
        case .classic:
            Circle().fill(SQDesign.plain ? Palette.textPrimary : .white)
                .overlay { if !SQDesign.plain { Circle().stroke(accent, lineWidth: 3) } }
                .frame(width: lit ? 18 : 15, height: lit ? 18 : 15)
                .shadow(color: Palette.shade(0.35), radius: 3, y: 1)
        }
    }

    private var eye: some View {
        Rectangle().fill(Color.white).frame(width: 6, height: 8)
            .overlay { Rectangle().fill(Palette.ornament).frame(width: 3, height: 3).offset(y: CGFloat(-min(1, max(-1, gain / 5))) * 2.5) }
    }
}
