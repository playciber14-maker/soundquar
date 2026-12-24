import SwiftUI

struct TopBarView: View {
    @ObservedObject var nav: NavigationModel
    @ObservedObject var theme: ThemeManager
    let updates: UpdateController
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            IconButton(symbol: "chevron.left", enabled: nav.canGoBack || nav.page == .playlist, action: nav.back)
            IconButton(symbol: "chevron.right", enabled: nav.canGoForward, action: nav.forward)
            IconButton(symbol: "arrow.clockwise", action: nav.reload)

            Spacer(minLength: 12)
            searchField
            Spacer(minLength: 12)

            UpdatePill(updates: updates, accent: theme.effectiveAccent)
            IconButton(symbol: "arrow.up.circle") { nav.open(path: "/upload") }
                .help("Загрузить трек")
        }
        .padding(.horizontal, 18)
        .frame(height: Palette.topBarHeight)
        .background { if SQDesign.look == .ribs { Color(hex: RibsColor.rail) } }    // the upper rail of the light table
        .overlay(alignment: .bottom) {
            if SQDesign.look == .ribs { Rectangle().fill(Palette.divider).frame(height: 1.5).allowsHitTesting(false) }
            if SQDesign.look == .gothic {
                // a dotted rule under the bar, like a line of an ASCII screen
                Text(String(repeating: "· ", count: 200)).font(.custom("Menlo", size: 9))
                    .foregroundStyle(Color(white: 0.3)).lineLimit(1).allowsHitTesting(false)
            }
        }
    }

    private var prompt: String {
        switch SQDesign.look {
        case .gothic: return "ПОИСК ▸ трек, артист, альбом"
        case .cute: return "кого слушаем? >_<"
        case .y2k: return "✦ что хочешь послушать? ✦"
        case .glitch: return "> поиск_"
        case .ribs: return "Трек, артист или ссылка"
        case .classic: return "Что хочешь послушать?"
        }
    }

    private var searchField: some View {
        let accent = theme.effectiveAccent
        return HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(searchFocused ? Palette.textPrimary : Palette.textMuted)
            TextField("", text: $nav.searchText,
                      prompt: Text(prompt).foregroundColor(Palette.textMuted))
                .textFieldStyle(.plain)
                .font(SQDesign.look == .gothic ? .custom("Menlo", size: 13) : (SQDesign.look == .cute ? .sqLabel(14, .regular) : .sq(14)))
                .foregroundStyle(Palette.textPrimary)
                .focused($searchFocused)
                .onSubmit { nav.submitSearch() }
            Text("⌘K")
                .font(.sqMono(11))
                .foregroundStyle(Palette.textMuted)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .overlay {
                    if SQDesign.look == .gothic { Rectangle().stroke(Color(white: 0.3), lineWidth: 1) }
                    else { Capsule().fill(Palette.ink.opacity(0.06)) }
                }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .frame(maxWidth: 620)
        .presetPanel(radius: 19, fill: SQDesign.look == .ribs ? Color(hex: RibsColor.well) : Palette.surface, opacity: 0.75, corners: false)
        .overlay {
            if searchFocused {
                switch SQDesign.look {
                case .gothic: Rectangle().stroke(Color.white, lineWidth: 1)
                case .cute: PixelRect(step: 4).stroke(accent, lineWidth: 2)
                case .y2k: Capsule().stroke(accent, lineWidth: 2)
                case .glitch: RoundedRectangle(cornerRadius: 4).stroke(accent, lineWidth: 1).shadow(color: accent, radius: 6)
                case .ribs: RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Palette.ornament, lineWidth: 1.5)
                case .classic: Capsule().stroke(accent.opacity(0.8), lineWidth: 1.2)
                }
            }
        }
        .onChange(of: nav.focusSearchTick) { _, _ in searchFocused = true }
    }
}

struct IconButton: View {
    let symbol: String
    var enabled = true
    var active = false
    var accent: Color = Palette.defaultAccent
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.sq(14, .semibold))
                .foregroundStyle(PresetHighlight.foreground(active: active, hover: hover && enabled))
                .frame(width: 34, height: 34)
                .background(PresetHighlight(active: active, hover: hover && enabled, accent: accent, round: true))
                .scaleEffect(SQDesign.look == .cute && hover && enabled ? 1.08 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.5), value: hover)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .onHover { hover = $0 }
    }
}
