import SwiftUI

// Shared pieces that give panels and buttons the look of the current preset:
//  Готика: square corners, 1 px grey rules, ASCII "+" corner marks, buttons invert on hover.
//  Creepy cute: very round, a dashed "stitched" seam, a little bounce on hover.
//  Классика: the soft glassy look the app had before.

/// "+" marks in the four corners of a panel, like the frames of an ASCII cracktro.
struct AsciiCorners: View {
    var color: Color = Color(white: 0.55)
    var inset: CGFloat = 3
    var body: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                Text("+").font(.custom("Menlo", size: 11)).foregroundStyle(color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: [Alignment.topLeading, .topTrailing, .bottomLeading, .bottomTrailing][i])
                    .offset(x: i % 2 == 0 ? -inset : inset, y: i < 2 ? -inset - 2 : inset + 2)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The panel background of the current preset (player bar, cards, search field).
struct PresetPanel: ViewModifier {
    var radius: CGFloat
    var fill: Color = Palette.surface
    var opacity: Double = 0.9
    var corners = true

    func body(content: Content) -> some View {
        switch SQDesign.preset {
        case .gothic:
            content
                .background(Rectangle().fill(Color.black.opacity(opacity)))
                .overlay(Rectangle().stroke(Color(white: 0.28), lineWidth: 1))
                .overlay(Rectangle().inset(by: 3).stroke(Color(white: 0.14), lineWidth: 1))
                .overlay { if corners { AsciiCorners() } }
        case .cute:
            // white panel, black stepped pixel outline, stitches along the top
            content
                .background(PixelRect(step: 4).fill(Palette.surface.opacity(opacity)))
                .overlay(PixelRect(step: 4).stroke(Palette.ornament, lineWidth: 2))
                .overlay(alignment: .top) { if corners { StitchRow().padding(.top, 8) } }
        case .y2k:
            // white card, navy outline like the poster frames, a faint sky shine on top
            let shape = RoundedRectangle(cornerRadius: min(radius, 18), style: .continuous)
            content
                .background(alignment: .top) {
                    shape.fill(LinearGradient(colors: [Color(hex: 0xdcebff).opacity(0.7), .clear], startPoint: .top, endPoint: .center))
                }
                .overlay(shape.stroke(Palette.ornament, lineWidth: 2))
                .background(PanelShadow(shape: shape, fill: Color.white.opacity(max(opacity, 0.86)),
                                         color: Color(hex: 0x1f4fd8).opacity(0.12), radius: 14, y: 6))
        case .glitch:
            // black panel, thin acid-green frame, violet neon around it
            let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
            content
                .overlay(shape.stroke(Palette.defaultAccent.opacity(0.55), lineWidth: 1))
                .background(PanelShadow(shape: shape, fill: Palette.surface.opacity(max(opacity, 0.88)),
                                        color: Palette.accent2.opacity(0.35), radius: 14, y: 0))
        case .classic:
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            content
                .background(shape.fill(fill.opacity(opacity)).background(.ultraThinMaterial, in: shape))
                .overlay(shape.stroke(Color.white.opacity(0.10), lineWidth: 1))
        }
    }
}

/// A panel's fill and soft shadow drawn once into a bitmap (stage 20e). A shadow on the panel itself made
/// the GPU work out its shape again on every frame of scrolling (Y2K and Glitchcore Home dropped to ~48 frames/s).
struct PanelShadow<S: Shape>: View {
    let shape: S
    let fill: Color
    let color: Color
    let radius: CGFloat
    var y: CGFloat = 0
    var body: some View {
        shape.fill(fill)
            .shadow(color: color, radius: radius, y: y)
            .padding(radius * 2)                  // room for the blur inside the bitmap
            .drawingGroup()
            .padding(-radius * 2)
            .allowsHitTesting(false)
    }
}

extension View {
    func presetPanel(radius: CGFloat = 26, fill: Color = Palette.surface, opacity: Double = 0.9, corners: Bool = true) -> some View {
        modifier(PresetPanel(radius: radius, fill: fill, opacity: opacity, corners: corners))
    }
}

/// Hover/selected background of a small control in the current preset.
struct PresetHighlight: View {
    var active: Bool
    var hover: Bool
    var accent: Color
    var round = false

    var body: some View {
        switch SQDesign.preset {
        case .gothic:
            Rectangle().fill(active || hover ? Color.white : .clear)
        case .cute:
            if active { PixelRect(step: 3).fill(accent).overlay(PixelRect(step: 3).stroke(Palette.ornament, lineWidth: 2)) }
            else { PixelRect(step: 3).fill(hover ? Color(hex: 0xffb3d1).opacity(0.55) : .clear) }
        case .y2k:
            if active { AquaGloss(color: accent, radius: round ? nil : 12) }
            else if round { Circle().fill(hover ? Color(hex: 0xb9d4ff).opacity(0.6) : .clear) }
            else { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hover ? Color(hex: 0xb9d4ff).opacity(0.55) : .clear) }
        case .glitch:
            ZStack(alignment: .leading) {
                Rectangle().fill(active ? Palette.defaultAccent.opacity(0.14) : (hover ? Palette.accent2.opacity(0.16) : .clear))
                if active {
                    Rectangle().fill(Palette.accent2).frame(width: 3).offset(x: 2)
                    Rectangle().fill(Palette.defaultAccent).frame(width: 3)
                }
            }
            .shadow(color: active ? Palette.defaultAccent.opacity(0.4) : .clear, radius: 8)
        case .classic:
            if round { Circle().fill(active ? accent.opacity(0.28) : (hover ? Color.white.opacity(0.08) : .clear)) }
            else { RoundedRectangle(cornerRadius: Palette.corner, style: .continuous)
                    .fill(active ? accent.opacity(0.28) : (hover ? Color.white.opacity(0.06) : .clear)) }
        }
    }

    /// Foreground over the highlight: gothic inverts (black on white).
    static func foreground(active: Bool, hover: Bool) -> Color {
        if SQDesign.preset == .gothic, active || hover { return .black }
        if SQDesign.preset == .y2k, active { return .white }
        if SQDesign.preset == .glitch, active { return Palette.defaultAccent }
        return active || hover ? Palette.textPrimary : Palette.textSecondary
    }
}

/// The app's mark for the current preset (sidebar brand, preset cards).
struct BrandMark: View {
    var size: CGFloat = 32
    var accent: Color

    var body: some View {
        switch SQDesign.preset {
        case .gothic:
            FleuryCross().fill(Color.white)
                .frame(width: size * 0.78, height: size * 0.78)
                .frame(width: size, height: size)
                .overlay(Rectangle().stroke(Color(white: 0.4), lineWidth: 1))
        case .cute:
            ZStack(alignment: .top) {
                PixelSprite(sprite: .bunny, pixel: size / 14).padding(.top, size * 0.12)
                PixelSprite(sprite: .bow, pixel: size / 22).offset(x: size * 0.02, y: size * 0.1)
            }
            .frame(width: size, height: size)
        case .y2k:
            ZStack {
                ChromeBlob(tilt: -10).frame(width: size * 0.96, height: size * 0.62)
                Sparkle().fill(Color.white).frame(width: size * 0.36, height: size * 0.46)
                    .shadow(color: Color(hex: 0x1f4fd8), radius: 2)
                    .offset(x: size * 0.26, y: -size * 0.2)
            }
            .frame(width: size, height: size)
        case .glitch:
            HoodEyes().frame(width: size, height: size)
                .shadow(color: Palette.accent2.opacity(0.8), radius: 6)
        case .classic:
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [accent, accent.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                Image(systemName: "waveform").font(.sq(size * 0.44, .bold)).foregroundStyle(Palette.onAccent)
            }
            .frame(width: size, height: size)
        }
    }
}

/// A section title in the preset's style:
///  Готика "+ TITLE" in monospace caps with a dotted rule; Creepy cute pixel font with a little heart;
///  Классика a large bold title.
struct PresetSectionTitle: View {
    let title: String
    var subtitle: String? = nil
    var count: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch SQDesign.preset {
            case .gothic:
                HStack(spacing: 10) {
                    Text("+ " + title.uppercased()).font(.custom("Menlo", size: 14).weight(.bold)).tracking(2)
                        .foregroundStyle(Palette.textPrimary).fixedSize()
                    if let count { Text("[\(count)]").font(.custom("Menlo", size: 12)).foregroundStyle(Palette.textMuted) }
                    Text(String(repeating: "· ", count: 120)).font(.custom("Menlo", size: 10))
                        .foregroundStyle(Color(white: 0.3)).lineLimit(1)
                }
            case .cute:
                HStack(spacing: 10) {
                    PixelSprite(sprite: .heart, pixel: 2.6)
                    Text(title.lowercased()).font(.sqTitle(26)).foregroundStyle(Palette.textPrimary)
                    if let count { Text("×\(count)").font(.sqLabel(14)).foregroundStyle(Palette.accent2) }
                }
            case .y2k:
                HStack(spacing: 10) {
                    Sparkle().fill(Palette.ornament).frame(width: 18, height: 22)
                    Text(title).font(.sqDisplay(26)).italic().foregroundStyle(Palette.ornament)
                    if let count { Text("×\(count)").font(.sqLabel(13)).foregroundStyle(Palette.accent2) }
                    Rectangle().fill(Palette.ornament).frame(height: 2).frame(maxWidth: .infinity)
                }
            case .glitch:
                HStack(spacing: 10) {
                    Text(">>").font(.sqLabel(14).weight(.bold)).foregroundStyle(Palette.defaultAccent)
                    ZStack {
                        Text(title.uppercased()).font(.sqDisplay(26)).foregroundStyle(Palette.accent2).offset(x: -2)
                        Text(title.uppercased()).font(.sqDisplay(26)).foregroundStyle(Palette.textPrimary)
                    }
                    .fixedSize()
                    if let count { Text("[\(count)]").font(.sqLabel(12)).foregroundStyle(Palette.defaultAccent) }
                }
            case .classic:
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).font(.sqDisplay(28, .bold)).foregroundStyle(Palette.textPrimary)
                    if let count { Text("\(count)").font(.sq(15)).foregroundStyle(Palette.textMuted) }
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(SQDesign.preset == .gothic ? .sq(14) : .sq(14.5))
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// The main action button of a page (play the flow, refresh…).
struct ActionButton: View {
    let title: String
    var symbol: String? = nil
    var filled = true
    var accent: Color = Palette.defaultAccent
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let symbol { Image(systemName: symbol).font(.sq(14, .semibold)) }
                Text(SQDesign.preset == .gothic ? title.uppercased() : title)
                    .font(SQDesign.preset == .gothic ? .custom("Menlo", size: 13).weight(.bold) : .sqLabel(16, .semibold))
                    .tracking(SQDesign.preset == .gothic ? 1.5 : 0)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 22).frame(height: 46)
            .background(background)
            .offset(y: SQDesign.preset == .cute && hover ? -2 : 0)
            .animation(.easeOut(duration: 0.12), value: hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { hover = $0 }
    }

    private var foreground: Color {
        switch SQDesign.preset {
        case .gothic: return (filled != hover) ? .black : .white
        case .cute: return Palette.textPrimary
        case .y2k: return filled ? .white : Palette.ornament
        case .glitch: return filled ? Palette.onAccent : Palette.defaultAccent
        case .classic: return filled ? Palette.onAccent : Palette.textPrimary
        }
    }

    @ViewBuilder private var background: some View {
        switch SQDesign.preset {
        case .y2k:
            if filled { AquaGloss(color: accent, pressed: hover) }
            else { Capsule().fill(Color.white.opacity(hover ? 1 : 0.8)).overlay(Capsule().stroke(Palette.ornament, lineWidth: 2)) }
        case .glitch:
            Rectangle().fill(filled ? accent.opacity(hover ? 1 : 0.9) : Color.black.opacity(0.6))
                .overlay(Rectangle().stroke(Palette.defaultAccent, lineWidth: 1))
                .shadow(color: Palette.defaultAccent.opacity(hover ? 0.8 : 0.4), radius: hover ? 14 : 8)
        case .gothic:
            Rectangle().fill((filled != hover) ? Color.white : Color.black)
                .overlay(Rectangle().stroke(Color.white, lineWidth: 1))
        case .cute:
            PixelRect(step: 4).fill(filled ? accent : Palette.surface)
                .overlay(PixelRect(step: 4).stroke(Palette.ornament, lineWidth: 2))
        case .classic:
            Capsule().fill(filled ? accent.opacity(hover ? 1 : 0.9) : Palette.ink.opacity(hover ? 0.12 : 0.07))
        }
    }
}

/// Tabs in the preset's style: "[ ОБЗОР ]" that invert (Готика), pixel buttons (Creepy cute), capsules (Классика).
struct PresetTabs<Tab: Hashable>: View {
    let tabs: [(tab: Tab, title: String, count: Int?)]
    @Binding var selection: Tab
    var accent: Color

    var body: some View {
        HStack(spacing: SQDesign.preset == .gothic || SQDesign.preset == .glitch ? 4 : 10) {
            ForEach(tabs, id: \.tab) { t in
                TabButton(title: t.title, count: t.count, active: selection == t.tab, accent: accent) {
                    withAnimation(.easeOut(duration: 0.15)) { selection = t.tab }
                }
            }
        }
    }

    private struct TabButton: View {
        let title: String
        let count: Int?
        let active: Bool
        let accent: Color
        let action: () -> Void
        @State private var hover = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 6) {
                    switch SQDesign.preset {
                    case .gothic:
                        Text(active ? "[ \(title.uppercased()) ]" : title.uppercased())
                            .font(.custom("Menlo", size: 12.5).weight(.bold)).tracking(1.5)
                    case .cute:
                        Text(title.lowercased()).font(.sqLabel(15, .medium))
                    case .y2k:
                        Text(title).font(.sq(14, .bold))
                    case .glitch:
                        Text(title.uppercased()).font(.sqLabel(12.5, .bold)).tracking(1)
                    case .classic:
                        Text(title).font(.sq(14, .semibold))
                    }
                    if let count {
                        Text("\(count)").font(.custom("Menlo", size: 11)).opacity(0.7)
                    }
                }
                .foregroundStyle(foreground)
                .padding(.horizontal, 14).frame(height: 34)
                .background(background)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pageHover { hover = $0 }
        }

        private var foreground: Color {
            switch SQDesign.preset {
            case .gothic: return active ? .black : (hover ? Palette.textPrimary : Palette.textSecondary)
            case .cute: return Palette.textPrimary
            case .y2k: return active ? .white : Palette.ornament
            case .glitch: return active ? Palette.onAccent : (hover ? Palette.defaultAccent : Palette.textSecondary)
            case .classic: return active ? Palette.textPrimary : Palette.textSecondary
            }
        }

        @ViewBuilder private var background: some View {
            switch SQDesign.preset {
            case .gothic:
                Rectangle().fill(active ? Color.white : .clear)
                    .overlay(Rectangle().stroke(Color(white: hover && !active ? 0.5 : 0.25), lineWidth: 1))
            case .cute:
                PixelRect(step: 3).fill(active ? accent : (hover ? Color(hex: 0xffb3d1).opacity(0.5) : Palette.surface))
                    .overlay(PixelRect(step: 3).stroke(Palette.ornament, lineWidth: 2))
            case .y2k:
                if active { AquaGloss(color: accent) }
                else { Capsule().fill(Color.white.opacity(hover ? 1 : 0.75)).overlay(Capsule().stroke(Palette.ornament.opacity(0.6), lineWidth: 1.5)) }
            case .glitch:
                Rectangle().fill(active ? accent : (hover ? Palette.accent2.opacity(0.2) : .clear))
                    .overlay(Rectangle().stroke(active ? accent : Palette.defaultAccent.opacity(0.35), lineWidth: 1))
                    .shadow(color: active ? accent.opacity(0.5) : .clear, radius: 8)
            case .classic:
                Capsule().fill(active ? accent.opacity(0.32) : Palette.ink.opacity(hover ? 0.09 : 0.05))
            }
        }
    }
}

/// A round or framed avatar in the preset's style.
struct PresetAvatar: View {
    let url: URL?
    var size: CGFloat = 96

    var body: some View {
        switch SQDesign.preset {
        case .gothic:
            ArtworkView(url: url, radius: 1).frame(width: size, height: size)
                .overlay(Rectangle().stroke(Color.white, lineWidth: 1))
                .padding(5).overlay(Rectangle().stroke(Color(white: 0.35), lineWidth: 1))
                .overlay(AsciiCorners(color: Color(white: 0.6), inset: 3))
        case .cute:
            ArtworkView(url: url, radius: 0).frame(width: size, height: size)
                .clipShape(PixelRect(step: 5))
                .overlay(PixelRect(step: 5).stroke(Palette.ornament, lineWidth: 3))
                .overlay(alignment: .top) { PixelSprite(sprite: .bow, pixel: 4).offset(y: -12) }
        case .y2k:
            ArtworkView(url: url, radius: size / 2).frame(width: size, height: size)
                .overlay(Circle().stroke(Palette.ornament, lineWidth: 3))
                .padding(4).overlay(Circle().stroke(Color.white, lineWidth: 3))
                .background(OrbitRing().stroke(Palette.ornament.opacity(0.7), lineWidth: 1.5)
                    .frame(width: size * 1.5, height: size * 0.42).rotationEffect(.degrees(-16)))
                .overlay(alignment: .topTrailing) { Sparkle().fill(Palette.accent2).frame(width: 18, height: 22).offset(x: 4, y: -2) }
        case .glitch:
            ArtworkView(url: url, radius: 4).frame(width: size, height: size)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.defaultAccent, lineWidth: 1.5))
                .shadow(color: Palette.accent2.opacity(0.8), radius: 12)
        case .classic:
            ArtworkView(url: url, radius: size / 2).frame(width: size, height: size)
        }
    }
}
