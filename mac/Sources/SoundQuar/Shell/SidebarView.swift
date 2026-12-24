import SwiftUI

/// A narrow rail of icons. Hovering it slides out the labels over the page (the page does not move).
/// Stage 20d: the menu is always laid out at its open width; opening only stretches the background,
/// moves the edge (transforms, no layout per frame) and fades the labels in. (No mask: a mask on the
/// full-height menu cost a GPU pass on every frame of scrolling.) `wide` (not animated) sets
/// the area that takes the mouse, so the hidden part never catches clicks meant for the page.
struct SidebarView: View {
    @ObservedObject var nav: NavigationModel
    @ObservedObject var theme: ThemeManager
    @State private var expanded = false
    @State private var wide = false

    static let railWidth: CGFloat = 72
    static let openWidth: CGFloat = 228

    private var accent: Color { theme.effectiveAccent }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Spacer().frame(height: 38) // room for the window buttons

            brand.padding(.bottom, 16)

            row("Главная", "house", .home)
            row("Поиск", "magnifyingglass", .search)
            row("Каталог", "safari", .discover)
            row("Библиотека", "books.vertical", .library)

            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.divider).frame(width: Self.railWidth - 24 - 28, height: 1).padding(.horizontal, 14)
                    .opacity(expanded ? 0 : 1)
                Text(SQDesign.look == .ribs ? "Быстрый доступ" : "БЫСТРЫЙ ДОСТУП")
                    .font(.sqLabel(SQDesign.look == .ribs ? 14 : 11)).tracking(SQDesign.look == .ribs ? 0 : 1.6)
                    .foregroundStyle(Palette.textMuted)
                    .fixedSize()
                    .padding(.leading, 14)
                    .opacity(expanded ? 1 : 0)
            }
            .frame(height: 30)
            .padding(.vertical, 4)

            row("История", "clock", .history)

            Spacer(minLength: 12)

            SidebarRow(title: "Профиль", symbol: "person.crop.circle", active: false, accent: accent, expanded: expanded, wide: wide) {
                nav.openLibrary()
            }
            SidebarRow(title: "Настройки", symbol: "gearshape", active: nav.page == .settings, accent: accent, expanded: expanded, wide: wide,
                       prepare: .settings) {
                nav.openSettings()
            }
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 12)
        .frame(width: Self.openWidth, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(alignment: .leading) {
            LinearGradient(colors: [Palette.sidebarTop, Palette.sidebarBottom], startPoint: .top, endPoint: .bottom)
                .scaleEffect(x: shown, anchor: .leading)
                .shadow(color: !expanded ? .clear : SQDesign.look == .ribs ? .black.opacity(0.25) : Palette.shade(0.55), radius: 24, x: 8)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) {
            Rectangle().fill(edge).frame(width: 1)
                .offset(x: (expanded ? Self.openWidth : Self.railWidth) - 1)
                .allowsHitTesting(false)
        }
        .frame(width: wide ? Self.openWidth : Self.railWidth, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { h in
            wide = h
            withAnimation(.easeOut(duration: 0.16)) { expanded = h }
        }
    }

    /// The visible part of the open width (1 = open).
    private var shown: CGFloat { expanded ? 1 : Self.railWidth / Self.openWidth }

    private var edge: Color {
        switch SQDesign.look {
        case .gothic: return Color(white: 0.22)
        case .y2k: return Palette.ornament
        case .glitch: return Palette.defaultAccent.opacity(0.45)
        case .ribs: return Palette.divider
        default: return Palette.ink.opacity(0.05)
        }
    }

    private var brand: some View {
        HStack(spacing: 12) {
            BrandMark(size: 34, accent: accent)
            Group {
                Text("SoundQuar")
                    .font(SQDesign.look == .gothic ? .sqTitle(19) : .sqDisplay(16, .semibold))
                    .italic(SQDesign.look == .y2k)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize()
                    .opacity(expanded ? 1 : 0)
            }
        }
        .padding(.leading, 7)
    }

    private func row(_ title: String, _ symbol: String, _ section: NavigationModel.Section) -> some View {
        SidebarRow(title: title, symbol: symbol, active: nav.activeSection == section,
                   accent: accent, expanded: expanded, wide: wide, prepare: Self.page(for: section)) { nav.open(section) }
    }

    /// The native page a sidebar item opens (prepared on hover, stage 20g).
    static func page(for section: NavigationModel.Section) -> NavigationModel.Page? {
        switch section {
        case .home: return .home
        case .discover: return .catalog
        case .library: return .library
        case .history: return .history
        case .search: return nil
        }
    }
}

struct SidebarRow: View {
    let title: String
    let symbol: String
    let active: Bool
    let accent: Color
    let expanded: Bool
    var wide = true
    var prepare: NavigationModel.Page? = nil
    let action: () -> Void
    @State private var hover = false
    /// Width of the row's highlight when the menu is closed (the rail minus its padding).
    private static let railRow = SidebarView.railWidth - 24

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.sq(16, .regular))
                    .frame(width: 24)
                Group {
                    Text(title).font(.sq(14, .medium)).fixedSize()
                    Spacer(minLength: 0)
                    if active && SQDesign.look == .gothic {
                        Text("†").font(.custom("Menlo", size: 13))
                    }
                    if active && SQDesign.look == .y2k {
                        Sparkle().fill(Color.white).frame(width: 11, height: 14)
                    }
                    if active && SQDesign.look == .glitch {
                        Text("<<").font(.sqLabel(12, .bold))
                    }
                }
                .opacity(expanded ? 1 : 0)
            }
            .foregroundStyle(PresetHighlight.foreground(active: active, hover: hover))
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 12)
            .frame(height: Palette.rowHeight + 2)
            .background(alignment: .leading) {
                // the highlight grows with the menu; a leaf shape, so only it is laid out again
                GeometryReader { g in
                    PresetHighlight(active: active, hover: hover, accent: accent)
                        .frame(width: expanded ? g.size.width : Self.railRow)
                }
            }
            .overlay(alignment: .leading) {
                // the open page gets a little ghost on the rail (creepy cute)
                if active && SQDesign.look == .cute {
                    PixelSprite(sprite: .heart, pixel: 1.6).offset(x: -11)
                }
            }
            .contentShape(LeadingStrip(width: wide ? .infinity : Self.railRow))
        }
        .buttonStyle(.plain)
        .help(title)
        .onHover { h in
            hover = h
            if h, let prepare { PagePrep.prepare(prepare) }
        }
        .accessibilityLabel(title)
    }
}

/// The leading `width` points of a rectangle (the part of a sidebar row that takes the mouse).
struct LeadingStrip: Shape {
    var width: CGFloat
    func path(in r: CGRect) -> Path { Path(CGRect(x: r.minX, y: r.minY, width: min(width, r.width), height: r.height)) }
}
