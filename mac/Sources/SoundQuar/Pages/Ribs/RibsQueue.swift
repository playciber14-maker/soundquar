import SwiftUI

/// The queue of "На рёбрах": a dark film with a spine, every track is a vertebra, the playing one is lit.
struct RibsQueue: View {
    @ObservedObject var queue: QueueModel
    let player: NowPlayingBridge
    let continueAfterList: Bool
    @EnvironmentObject private var motion: MotionGate

    static let width: CGFloat = 460
    static let soft = Color(hex: RibsColor.onFilmSoft), bright = Color(hex: RibsColor.onFilm)

    var body: some View {
        let up = queue.upcoming, related = up.firstIndex { $0.source == .related }
        VStack(spacing: 0) {
            header(up.count)
            List {
                if let c = queue.current { Row(entry: c, playing: true, book: player.trackActions.playlists, onPlay: {}, onRemove: nil).moveDisabled(true).filmRow() }
                if up.isEmpty { note("Дальше ничего нет").moveDisabled(true).filmRow() }
                ForEach(Array(up.enumerated()), id: \.element.id) { i, e in
                    VStack(spacing: 0) {
                        if i == related { note("Похожие треки · продолжение после списка") }
                        Row(entry: e, playing: false, book: player.trackActions.playlists, onPlay: { player.playQueued(entry: e.id) }, onRemove: { player.removeQueued(entry: e.id) })
                    }
                    .filmRow()
                }
                .onMove { from, to in player.moveQueued(from: from, to: to) }
                note(QueueTail.of(repeat: queue.repeatMode, continueAfterList: continueAfterList).text).padding(.vertical, 6).moveDisabled(true).filmRow()
            }
            .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 10).environment(\.colorScheme, .dark)
            // the next vertebra moves up into the place of the last one
            .animation(motion.running ? .timingCurve(0.77, 0, 0.175, 1, duration: 0.42) : nil, value: queue.current?.id)
        }
        .frame(width: Self.width).frame(maxHeight: 712)
        .background(LinearGradient(stops: [.init(color: Color(hex: 0x071220), location: 0), .init(color: Color(hex: 0x0c1d2e), location: 0.24), .init(color: Color(hex: 0x0a1826), location: 1)], startPoint: .leading, endPoint: .trailing))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .background { FilmShadow(radius: 6) }
        .overlay(alignment: .topLeading) { ForEach([62.0, 382.0], id: \.self) { x in FilmClip().offset(x: x, y: -7) } }
        .padding(.top, 9)
    }

    private func header(_ n: Int) -> some View {
        HStack(alignment: .center, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Очередь").font(.fira(24, bold: true)).foregroundStyle(Self.bright).accessibilityAddTraits(.isHeader)
                // a long queue leaves no room for the first word
                ViewThatFits(in: .horizontal) {
                    Text(n == 0 ? "Дальше пусто" : "Далее: \(n) \(QueuePanel.tracksWord(n))").lineLimit(1).fixedSize()
                    Text("\(n) \(QueuePanel.tracksWord(n))").lineLimit(1)
                }
                .font(.fira(16)).foregroundStyle(Self.soft)
            }
            Spacer(minLength: 0)
            FilmButton(title: "Очистить следующее") { player.clearUpcoming() }.disabled(n == 0).opacity(n == 0 ? 0.45 : 1).help("Убрать всё, что ждёт после текущего трека")
            FilmButton(symbol: "xmark") { player.closeQueue() }.keyboardShortcut(.cancelAction).help("Закрыть (Esc)").accessibilityLabel("Закрыть очередь")
        }
        .padding(.leading, 24).padding(.trailing, 8).frame(height: 66)
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.fira(15)).foregroundStyle(Self.soft).fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 85).padding(.trailing, 12).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct Row: View {
        let entry: QueueEntry
        let playing: Bool
        var book: PlaylistBook?
        let onPlay: () -> Void
        let onRemove: (() -> Void)?
        @State private var hover = false

        var body: some View {
            let t = entry.track, title = t.title.isEmpty ? "Без названия" : t.title
            HStack(spacing: 12) {
                FilmPicture(["vert"], tint: playing ? .red : .film, look: .light).frame(width: 74, height: 39.67).padding(.trailing, -1)
                VStack(alignment: .leading, spacing: playing ? -3 : 0) {
                    if playing { HandText(title, 29, color: Color(hex: RibsColor.litTitle)) } else { Text(title).font(.fira(17, bold: true)).foregroundStyle(RibsQueue.bright).lineLimit(1) }
                    Text(t.artist).font(.fira(15)).foregroundStyle(RibsQueue.soft).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if entry.queued && !playing { Text("добавлено").font(.fira(15)).foregroundStyle(Color(hex: 0xf3be5b)).fixedSize() }
                if let onRemove, hover {
                    FilmButton(symbol: "xmark", size: 11, action: onRemove).help("Убрать из очереди").padding(.trailing, -10)
                } else {
                    Text(Clock.format(t.durationMs / 1000)).font(.fira(16)).monospacedDigit().foregroundStyle(RibsQueue.bright).frame(minWidth: 34, alignment: .trailing).fixedSize()
                }
            }
            .padding(.trailing, 12).frame(height: 52)
            .background(RibsQueue.soft.opacity(hover && !playing ? 0.09 : 0))
            .overlay(alignment: .bottom) { Rectangle().fill(Color(hex: 0x8fb2c4).opacity(0.16)).frame(height: 1).padding(.leading, 85).padding(.trailing, 12) }
            .contentShape(Rectangle())
            .onTapGesture { onPlay() }
            .onHover { hover = $0 }
            .contextMenu {
                if !playing {
                    Button("Играть сейчас", action: onPlay)
                    if let onRemove { Button("Убрать из очереди", action: onRemove) }
                }
                if let book { AddToPlaylistMenu(track: entry.track, book: book) }
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(playing ? [.isSelected] : [.isButton])
            .help(playing ? "Играет сейчас" : "Нажмите, чтобы играть; перетащите, чтобы изменить порядок")
        }
    }
}

private extension View {
    func filmRow() -> some View { listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear) }
}

/// A button on dark film.
struct FilmButton: View {
    var title: String?
    var symbol: String?
    var size: CGFloat = 13
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Group {
                if let title { Text(title).font(.fira(15.5, bold: true)).padding(.horizontal, 8) }
                if let symbol { Image(systemName: symbol).font(.system(size: size, weight: .bold)).frame(width: 30) }
            }
            .foregroundStyle(hover ? .white : RibsQueue.bright).frame(height: 32).background(RibsQueue.soft.opacity(hover ? 0.16 : 0)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}
