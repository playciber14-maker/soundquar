import SwiftUI

/// The frame of the theme's pages: it scrolls, its things lie on the table by their places, never wider than `most`.
struct RibsScroll<Content: View>: View {
    static var most: CGFloat { 1368 }
    var bottomInset: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content
    init(bottomInset: CGFloat, @ViewBuilder content: @escaping (CGFloat) -> Content) { self.bottomInset = bottomInset; self.content = content }

    var body: some View {
        GeometryReader { g in
            ScrollView {
                content(g.size.width).padding(.bottom, 34 + bottomInset).frame(width: g.size.width, alignment: .top)
            }
        }
    }
}

enum RibsGrid {
    /// How many things of about `size` fit side by side and how wide each gets.
    static func fit(_ width: CGFloat, size: CGFloat, gap: CGFloat, most: CGFloat) -> (n: Int, size: CGFloat) {
        let n = max(1, Int((width + gap) / (size + gap)))
        return (n, min(most, ((width - gap * CGFloat(n - 1)) / CGFloat(n)).rounded(.down)))
    }
}

/// Things of one size in rows, built as they scroll into view.
struct RibsShelfGrid<Item: Identifiable, Cell: View>: View {
    let items: [Item]
    let width: CGFloat
    var size: CGFloat = 186
    var gap: CGFloat = 30
    var most: CGFloat = 200
    var down: CGFloat = 26
    @ViewBuilder let cell: (Item, CGFloat) -> Cell
    var body: some View {
        let f = RibsGrid.fit(width, size: size, gap: gap, most: most)
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(f.size), spacing: gap, alignment: .topLeading), count: f.n), alignment: .leading, spacing: down) {
            ForEach(items) { cell($0, f.size) }
        }
        .frame(width: width, alignment: .leading)
    }
}

/// A heading in the plain face with a count.
struct FilmTitle: View {
    let title: String
    var count: Int?
    var size: CGFloat = 22
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.fira(size, bold: true)).foregroundStyle(Palette.textPrimary)
            if let count { Text("\(count)").font(.fira(size * 0.77)).foregroundStyle(Palette.textMuted) }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// Small print on the table.
struct SmallPrint: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.fira(14.5)).foregroundStyle(Palette.textMuted) }
}

/// "Синхронизировано", "Обновляю…", "Показаны данные от …" next to a green tick.
struct RibsSync: View {
    let refreshing: Bool
    let shownFrom: Date?
    let error: String?
    var body: some View {
        HStack(spacing: 8) {
            if refreshing { ProgressView().controlSize(.small) } else if shownFrom != nil { Image(systemName: "clock.arrow.circlepath").font(.system(size: 13, weight: .semibold)) } else { PencilTick() }
            Text(refreshing ? "Обновляю…" : shownFrom.map { "Показаны данные от \(SyncPill.time.string(from: $0))" } ?? "Синхронизировано").font(.fira(16)).lineLimit(1)
        }
        .foregroundStyle(shownFrom != nil && !refreshing ? Palette.tone(0xfcd34d) : Palette.textPrimary)
        .help(error.map { "Не удалось обновить: \($0)" } ?? "")
    }
}

/// A genre written next to its bone, with its share.
struct GenreLabel: View {
    let name: String
    var share: Int?
    var size: CGFloat = 29
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            HandText(name, size)
            if let share { HandText("\(share)%", size, color: Palette.defaultAccent).fixedSize() }
        }
    }
}

/// "‹ Библиотека": the way back.
struct RibsBack: View {
    let title: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) { Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)); Text(title).font(.fira(17, bold: true)) }
                .foregroundStyle(Palette.textPrimary).padding(.horizontal, 12).frame(height: 38)
                .background(Palette.ornament.opacity(hover ? 0.08 : 0)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}
