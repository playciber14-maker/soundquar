import SwiftUI

/// Native History page: the last plays (from the play history the Library already loads), by day.
struct HistoryPage: View {
    @ObservedObject var library: LibraryModel
    // Not observed: pages only call it. Observing it re-drew every kept page on each page switch (2026-11-27).
    let nav: NavigationModel
    @ObservedObject var theme: ThemeManager
    @ObservedObject var player: NowPlayingBridge
    var bottomInset: CGFloat = 0

    private var accent: Color { theme.effectiveAccent }
    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.dateFormat = "HH:mm"; return f
    }()

    var body: some View {
        if SQDesign.look == .ribs { RibsHistory(library: library, nav: nav, player: player, bottomInset: bottomInset) } else { plain }
    }

    private var plain: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                if library.history.isEmpty {
                    Text(library.state == .ready ? "История прослушиваний пуста." : "Загружаю историю…")
                        .font(.sq(14)).foregroundStyle(Palette.textMuted)
                }
                // A timeline: a line down the left with a marker for each day.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(HistoryDays.group(library.history)) { day in
                        HStack(alignment: .top, spacing: 18) {
                            VStack(spacing: 0) {
                                DayMarker(accent: accent).frame(width: 30, height: 30)
                                Rectangle().fill(lineColor).frame(width: SQDesign.look == .cute ? 3 : 1)
                                    .frame(maxHeight: .infinity)
                            }
                            .frame(width: 30)
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 12) {
                                    Text(dayTitle(day.title)).font(dayFont).tracking(SQDesign.look == .cute || SQDesign.look == .ribs ? 0 : 2)
                                        .foregroundStyle(Palette.textPrimary)
                                    Text(SQDesign.look == .gothic ? "[\(day.entries.count)]" : "\(day.entries.count)")
                                        .font(.sqMono(12)).foregroundStyle(Palette.textMuted)
                                }
                                .frame(height: 30)
                                VStack(spacing: 2) {
                                    ForEach(day.entries) { e in
                                        TrackRow(track: e.track, lead: Self.time.string(from: e.playedAt),
                                                 trailing: [e.track.genre, Clock.format(e.track.durationMs / 1000)].compactMap { $0 }.joined(separator: "  ·  "),
                                                 playing: isPlaying(e.track)) {
                                            player.play(e.track, in: library.history.map(\.track))
                                        }
                                    }
                                }
                                .padding(.bottom, 26)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 26)
            .padding(.bottom, 28 + bottomInset)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { library.loadIfNeeded() }
    }

    private var lineColor: Color {
        switch SQDesign.look {
        case .gothic: return Color(white: 0.3)
        case .cute: return Palette.ornament
        case .y2k: return Palette.ornament.opacity(0.6)
        case .glitch: return Palette.defaultAccent.opacity(0.5)
        case .ribs: return Palette.divider
        case .classic: return SQDesign.plain ? Palette.divider : accent.opacity(0.35)
        }
    }

    private var dayFont: Font {
        switch SQDesign.look {
        case .gothic: return .custom("Menlo", size: 13).weight(.bold)
        case .cute: return .sqTitle(20)
        case .y2k, .glitch: return .sqLabel(13, .bold)
        case .ribs: return .sq(18, .semibold)
        case .classic: return .sq(13, .semibold)
        }
    }

    private func dayTitle(_ t: String) -> String {
        switch SQDesign.look {
        case .gothic: return "+ " + t.uppercased()
        case .cute: return t.lowercased()
        case .y2k: return "✦ " + t.uppercased()
        case .glitch: return ">> " + t.uppercased()
        case .ribs: return t
        case .classic: return t.uppercased()
        }
    }

    private func isPlaying(_ t: Track) -> Bool {
        player.state.hasTrack && (t.permalinkURL.map { u in player.state.trackURL.map { NavigationModel.samePage(u, $0) } ?? false } ?? false)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                switch SQDesign.look {
                case .gothic:
                    Text("+ PLAY LOG · ЖУРНАЛ ПРОСЛУШИВАНИЙ").font(.custom("Menlo", size: 11)).tracking(2).foregroundStyle(Palette.textMuted)
                case .cute:
                    Text("что ты слушал(а) x_x").font(.sqLabel(13)).foregroundStyle(Palette.accent2)
                case .y2k, .glitch:
                    PresetKicker("Журнал")
                case .ribs: EmptyView()
                case .classic:
                    Text("ЖУРНАЛ").font(.sq(12, .semibold)).tracking(2).foregroundStyle(Palette.textMuted)
                }
                PageTitle(text: SQDesign.look == .cute ? "история" : SQDesign.title("История", "History"), size: 42)
                Text(library.history.isEmpty ? "Что вы слушали недавно" : "\(library.history.count) последних прослушиваний")
                    .font(.sq(15)).foregroundStyle(Palette.textSecondary)
            }
            Spacer()
            HStack(spacing: 6) {
                IconButton(symbol: "arrow.clockwise", accent: accent) { library.refresh() }.help("Обновить")
                IconButton(symbol: "arrow.up.right", accent: accent) { nav.open(path: "/you/history") }.help("Открыть на сайте")
            }
        }
    }
}

/// The marker of a day on the History timeline: a cross (Готика), a pixel x_x face (Creepy cute), a dot (Классика).
struct DayMarker: View {
    let accent: Color
    var body: some View {
        switch SQDesign.look {
        case .gothic: IronCross().fill(Color.white).frame(width: 18, height: 18)
        case .cute: PixelSprite(sprite: .xFace, pixel: 2.6)
        case .y2k: Sparkle().fill(Palette.ornament).frame(width: 18, height: 22)
        case .glitch: BiohazardMark(color: Palette.defaultAccent).frame(width: 18, height: 18).shadow(color: Palette.defaultAccent, radius: 5)
        case .ribs: Vertebra().fill(Color(hex: RibsColor.bone)).frame(width: 13, height: 22)
        case .classic: Circle().fill(accent).frame(width: 12, height: 12).shadow(color: SQDesign.plain ? .clear : accent, radius: 6)
        }
    }
}
