import SwiftUI

/// "Play next" / "Add to queue" for the track cards and rows of every page (0.9.1): one object for the whole app, handed
/// down by RootView, so a page does not need the player.
@MainActor
final class TrackQueueActions {
    private weak var player: NowPlayingBridge?
    init(player: NowPlayingBridge) { self.player = player }
    func enqueue(_ t: Track, next: Bool) { player?.enqueue(t, next: next) }
    /// The user's own playlists (0.14.0): "Добавить в плейлист" of the same menus. Nil in previews of single parts.
    var playlists: PlaylistBook?
}

private struct TrackQueueKey: EnvironmentKey { static let defaultValue: TrackQueueActions? = nil }
extension EnvironmentValues {
    var trackQueue: TrackQueueActions? {
        get { self[TrackQueueKey.self] }
        set { self[TrackQueueKey.self] = newValue }
    }
}

/// The right-click menu of a track card or row: "Играть следующим", "В очередь" and "Добавить в плейлист". Nothing
/// where no player is handed down (previews of single parts).
struct TrackQueueMenu: ViewModifier {
    let track: Track
    @Environment(\.trackQueue) private var actions

    func body(content: Content) -> some View {
        if let actions {
            content.contextMenu {
                Button { actions.enqueue(track, next: true) } label: { Label("Играть следующим", systemImage: "text.line.first.and.arrowtriangle.forward") }
                Button { actions.enqueue(track, next: false) } label: { Label("В очередь", systemImage: "text.append") }
                if let book = actions.playlists { Divider(); AddToPlaylistMenu(track: track, book: book) }
            }
        } else {
            content
        }
    }
}

extension View {
    func trackQueueMenu(_ t: Track) -> some View { modifier(TrackQueueMenu(track: t)) }
}

/// The queue button of the player bar: opens and closes the queue screen.
struct QueueButton: View {
    @ObservedObject var presence: PlayerPresence
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let on = presence.queueOpen
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: "list.bullet").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? (SQDesign.look == .classic ? accent : Palette.defaultAccent)
                                        : (hover ? Palette.textPrimary : Palette.textMuted))
                Circle().fill(on ? (SQDesign.look == .classic ? accent : Palette.defaultAccent) : .clear)
                    .frame(width: 4, height: 4)
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(on ? "Закрыть очередь" : "Очередь")
        .accessibilityLabel("Очередь")
    }
}

/// Repeat: off, the list, one track. The accent colour and a dot while on; "1" on the icon for one track.
struct RepeatToggle: View {
    let mode: RepeatMode
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        let on = mode != .off
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: mode == .one ? "repeat.1" : "repeat").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? (SQDesign.look == .classic ? accent : Palette.defaultAccent)
                                        : (hover ? Palette.textPrimary : Palette.textMuted))
                Circle().fill(on ? (SQDesign.look == .classic ? accent : Palette.defaultAccent) : .clear)
                    .frame(width: 4, height: 4)
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { hover = $0 }
        .help(Self.help(mode))
        .accessibilityLabel("Повтор")
        .accessibilityValue(Self.label(mode))
    }

    static func label(_ m: RepeatMode) -> String {
        switch m { case .off: return "выключен"; case .all: return "весь список"; case .one: return "один трек" }
    }
    static func help(_ m: RepeatMode) -> String {
        switch m {
        case .off: return "Повтор выключен. Нажмите: повторять список"
        case .all: return "Повтор списка. Нажмите: повторять один трек"
        case .one: return "Повтор трека. Нажмите: выключить повтор"
        }
    }
}

/// The queue screen (0.9.1): what plays now, what comes next (cover, title, artist), a click plays a track, × takes it out,
/// dragging changes the order, "Очистить следующее"; at the bottom what comes after the list. A `List`, so even thousands of
/// tracks of a long playlist are drawn only as far as they are seen.
struct QueuePanel: View {
    @ObservedObject var queue: QueueModel
    let player: NowPlayingBridge
    let accent: Color
    /// The setting "Продолжать после списка" (read when the screen opens).
    var continueAfterList: Bool = Prefs.continueAfterList

    static let width: CGFloat = 384

    var body: some View {
        if SQDesign.look == .ribs { RibsQueue(queue: queue, player: player, continueAfterList: continueAfterList) } else { plain }
    }

    @ViewBuilder private var plain: some View {
        let up = queue.upcoming
        let firstRelated = up.firstIndex { $0.source == .related }
        VStack(alignment: .leading, spacing: 0) {
            header(count: up.count)
            List {
                if let cur = queue.current {
                    sectionTitle("Сейчас играет")
                    QueueRow(entry: cur, isCurrent: true, accent: accent, book: player.trackActions.playlists, onPlay: {}, onRemove: nil)
                        .moveDisabled(true)
                        .listRowStyle()
                }
                sectionTitle(up.isEmpty ? "Дальше ничего нет" : "Далее")
                ForEach(Array(up.enumerated()), id: \.element.id) { i, e in
                    QueueRow(entry: e, isCurrent: false, accent: accent, relatedStart: i == firstRelated, book: player.trackActions.playlists,
                             onPlay: { player.playQueued(entry: e.id) },
                             onRemove: { player.removeQueued(entry: e.id) })
                        .listRowStyle()
                }
                .onMove { from, to in player.moveQueued(from: from, to: to) }
                Text(QueueTail.of(repeat: queue.repeatMode, continueAfterList: continueAfterList).text)
                    .font(.sq(12)).foregroundStyle(Palette.textMuted)
                    .padding(.vertical, 10)
                    .moveDisabled(true)
                    .listRowStyle()
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 10)
        }
        .frame(width: Self.width)
        .frame(maxHeight: 600)
        .presetPanel(radius: 24, opacity: SQDesign.look == .classic ? 0.94 : 1, corners: false)
        .shadow(color: SQDesign.look == .ribs ? .black.opacity(0.18) : Palette.shade(0.4), radius: 20, y: 8)
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(SQDesign.look == .gothic ? "ОЧЕРЕДЬ" : "Очередь").font(.sqDisplay(17, .semibold)).foregroundStyle(Palette.textPrimary)
                Text(count == 0 ? "Дальше пусто" : "Далее: \(count) \(Self.tracksWord(count))")
                    .font(.sq(12)).foregroundStyle(Palette.textMuted)
            }
            Spacer(minLength: 6)
            QueueTextButton(title: "Очистить следующее", enabled: count > 0) { player.clearUpcoming() }
                .help("Убрать всё, что ждёт после текущего трека")
            IconControl(symbol: "xmark", size: 12) { player.closeQueue() }
                .keyboardShortcut(.cancelAction)
                .help("Закрыть (Esc)")
        }
        .padding(.leading, 18).padding(.trailing, 10).padding(.top, 14).padding(.bottom, 8)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(SQDesign.look == .gothic ? text.uppercased() : text)
            .font(SQDesign.look == .gothic ? .custom("Menlo", size: 10.5) : .sq(11.5, .semibold))
            .foregroundStyle(Palette.textMuted)
            .padding(.top, 8).padding(.bottom, 2)
            .moveDisabled(true)
            .listRowStyle()
    }

    /// "трек", "трека", "треков".
    static func tracksWord(_ n: Int) -> String {
        let a = n % 100, b = n % 10
        if (11...14).contains(a) { return "треков" }
        if b == 1 { return "трек" }
        if (2...4).contains(b) { return "трека" }
        return "треков"
    }
}

private extension View {
    func listRowStyle() -> some View {
        listRowInsets(EdgeInsets(top: 1, leading: 10, bottom: 1, trailing: 10))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

/// A small text button in the preset's style ("Очистить следующее").
struct QueueTextButton: View {
    let title: String
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(SQDesign.look == .gothic ? title.uppercased() : title)
                .font(SQDesign.look == .gothic ? .custom("Menlo", size: 10.5) : .sq(12, .medium))
                .foregroundStyle(PresetHighlight.foreground(active: false, hover: hover && enabled))
                .padding(.horizontal, 10).frame(height: 28)
                .background(PresetHighlight(active: false, hover: hover && enabled, accent: Palette.defaultAccent))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onHover { hover = $0 }
    }
}

/// One track of the queue screen.
struct QueueRow: View {
    let entry: QueueEntry
    let isCurrent: Bool
    let accent: Color
    /// The first of the similar tracks ("continue after the list"): a line above it says so.
    var relatedStart = false
    var book: PlaylistBook?
    let onPlay: () -> Void
    let onRemove: (() -> Void)?
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if relatedStart {
                Text(SQDesign.look == .gothic ? "ПОХОЖИЕ ТРЕКИ · ПРОДОЛЖЕНИЕ ПОСЛЕ СПИСКА" : "Похожие треки · продолжение после списка")
                    .font(SQDesign.look == .gothic ? .custom("Menlo", size: 10) : .sq(11, .semibold))
                    .foregroundStyle(SQDesign.look == .y2k ? Palette.ornament : Palette.accent2)
                    .padding(.top, 8)
            }
            HStack(spacing: 10) {
                ArtworkView(url: Artwork.sized(entry.track.artworkURL ?? entry.track.artistAvatarURL, "t200x200"), radius: coverRadius)
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.track.title.isEmpty ? "Без названия" : entry.track.title)
                        .font(.sq(13.5, .medium)).foregroundStyle(isCurrent ? currentTitle : Palette.textPrimary).lineLimit(1)
                    Text(SQDesign.look == .gothic ? entry.track.artist.uppercased() : entry.track.artist)
                        .font(SQDesign.look == .gothic ? .custom("Menlo", size: 10.5) : .sq(12))
                        .foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if entry.queued && !isCurrent {
                    Text("добавлено").font(.sq(10.5, .medium)).foregroundStyle(Palette.textMuted)
                        .padding(.horizontal, 6).frame(height: 18)
                        .overlay(Capsule().stroke(Palette.ink.opacity(0.25), lineWidth: 1))
                        .fixedSize()
                }
                if let onRemove, hover {
                    Button(action: onRemove) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.textSecondary)
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Убрать из очереди")
                } else {
                    Text(Clock.format(entry.track.durationMs / 1000)).font(.sqMono(11)).monospacedDigit()
                        .foregroundStyle(Palette.textMuted).frame(minWidth: 26, alignment: .trailing)
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 8)
            .background(rowBackground)
            .contentShape(Rectangle())
            .onTapGesture { onPlay() }
        }
        .onHover { hover = $0 }
        .contextMenu {
            if !isCurrent {
                Button("Играть сейчас", action: onPlay)
                if let onRemove { Button("Убрать из очереди", action: onRemove) }
            }
            if let book { AddToPlaylistMenu(track: entry.track, book: book) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [.isButton])
        .help(isCurrent ? "Играет сейчас" : "Нажмите, чтобы играть; перетащите, чтобы изменить порядок")
    }

    private var coverRadius: CGFloat {
        switch SQDesign.look { case .gothic: return 1; case .cute: return 0; case .glitch, .ribs: return 3; case .classic, .y2k: return 8 }
    }

    /// The playing track's title: the second accent, navy in Y2K (pink on the light blue highlight was hard to read).
    private var currentTitle: Color { SQDesign.look == .y2k ? Palette.ornament : Palette.accent2 }

    @ViewBuilder private var rowBackground: some View {
        let lit = hover || isCurrent
        switch SQDesign.look {
        case .gothic:
            Rectangle().fill(Palette.ink.opacity(lit ? 0.08 : 0))
                .overlay(alignment: .leading) { if lit { Rectangle().fill(Color.white).frame(width: 2) } }
        case .cute:
            PixelRect(step: 3).fill(Color(hex: 0xffb3d1).opacity(lit ? 0.45 : 0))
        case .y2k:
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: 0xb9d4ff).opacity(lit ? 0.5 : 0))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.ornament.opacity(isCurrent ? 0.8 : 0), lineWidth: 1.5))
        case .glitch:
            Rectangle().fill(Palette.accent2.opacity(lit ? 0.14 : 0))
                .overlay(alignment: .leading) { if lit { Rectangle().fill(Palette.defaultAccent).frame(width: 2) } }
        case .ribs:
            Rectangle().fill(Palette.ornament.opacity(lit ? 0.07 : 0))
                .overlay(alignment: .leading) { if isCurrent { Rectangle().fill(Palette.defaultAccent).frame(width: 3) } }
        case .classic:
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.ink.opacity(lit ? 0.07 : 0))
        }
    }
}
