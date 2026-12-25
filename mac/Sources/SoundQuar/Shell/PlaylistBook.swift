import Combine
import SwiftUI

/// The user's own playlists for the menus and the "new playlist" card (0.14.0): one object for the whole app. The changes
/// themselves are made by `PlaylistWriter`; here is what is shown, asked and told.
@MainActor
final class PlaylistBook: ObservableObject {
    /// The open "new playlist" card.
    struct Draft: Equatable {
        var track: Track?                  // goes into the new playlist first
        var title = ""
        var isPrivate = true
        var saving = false
        var error: String?
    }
    @Published var draft: Draft? { didSet { if (draft == nil) != (oldValue == nil) { watchEscape(draft != nil) } } }
    /// The own playlists as the library shows them.
    @Published private(set) var playlists: [PlaylistItem] = []

    private let writer: PlaylistWriter
    private var watch: AnyCancellable?
    /// A short message over the player (`NowPlayingBridge.say`).
    var say: (String, Double) -> Void = { _, _ in }
    /// The track is in the playlist now, which has `count` tracks (the library and the open playlist page follow).
    var onAdded: (_ track: Track, _ playlist: Int, _ count: Int) -> Void = { _, _, _ in }
    var onCreated: (_ playlist: PlaylistItem, _ track: Track?) -> Void = { _, _ in }
    /// SoundCloud did not answer a "create": the library is read again, the playlist may be there.
    var onUnsure: () -> Void = {}

    init(writer: PlaylistWriter, own: AnyPublisher<[PlaylistItem], Never>) {
        self.writer = writer
        watch = own.removeDuplicates().sink { [weak self] in self?.playlists = $0 }
    }

    /// The whole app's book: the library and the open playlist page follow what is changed here.
    convenience init(api: SCApi, library: LibraryModel, page: PlaylistModel, player: NowPlayingBridge) {
        self.init(writer: PlaylistWriter(site: api.playlistSite()), own: library.$ownPlaylists.eraseToAnyPublisher())
        say = { [weak player] text, seconds in player?.say(text, for: seconds) }
        onAdded = { [weak library, weak page] t, id, count in library?.noteAdded(t, to: id, count: count); page?.noteAdded(t, to: id) }
        onCreated = { [weak library] p, first in library?.noteCreated(p, first: first) }
        onUnsure = { [weak library] in library?.refresh() }
    }

    /// Puts `track` at the end of `playlist` and tells how it went.
    @discardableResult
    func add(_ track: Track, to playlist: PlaylistItem) -> Task<Void, Never> {
        Task {
            // only a slow answer is worth a message of its own
            let waiting = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 900_000_000)
                if !Task.isCancelled { self?.say("Добавляю в «\(playlist.title)»…", 25) }
            }
            let text: String
            do {
                switch try await writer.add(track: track.id, to: playlist.id) {
                case .added(let count):
                    text = "Добавлено в «\(playlist.title)»"
                    onAdded(track, playlist.id, count)
                case .already: text = "Уже есть в «\(playlist.title)»"
                }
            } catch PlaylistError.full {
                text = "В «\(playlist.title)» уже \(PlaylistRules.maxTracks) треков, больше SoundCloud не разрешает"
            } catch { text = "Не добавлено в «\(playlist.title)». \(error.localizedDescription)" }
            waiting.cancel()
            say(text, text.hasPrefix("Не добавлено") ? 7 : 3.5)
        }
    }

    func openDraft(track: Track? = nil) { draft = Draft(track: track) }
    func closeDraft() { if draft?.saving != true { draft = nil } }

    /// Esc closes the card and nothing under it. Not a SwiftUI shortcut: the queue screen and the player card have one for the same
    /// key, and after a second one is gone SwiftUI no longer hears the first.
    private var escape: Any?
    private func watchEscape(_ on: Bool) {
        if let escape { NSEvent.removeMonitor(escape) }
        escape = !on ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 53, let self, self.draft != nil, (e.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return e }
            self.closeDraft()
            return nil
        }
    }

    /// "Создать" on the card. A failure stays on the card, with what was typed.
    @discardableResult
    func create() -> Task<Void, Never>? {
        guard var d = draft, !d.saving else { return nil }
        do { _ = try PlaylistRules.title(d.title) } catch { d.error = error.localizedDescription; draft = d; return nil }
        d.saving = true; d.error = nil
        draft = d
        return Task {
            do {
                let p = try await writer.create(title: d.title, isPrivate: d.isPrivate, tracks: d.track.map { [$0.id] } ?? [])
                onCreated(p, d.track)
                draft = nil
                say(d.track == nil ? "Плейлист «\(p.title)» создан" : "Плейлист «\(p.title)» создан, трек уже в нём", 4)
            } catch {
                let unsure = (error as? SCApi.ApiError)?.unsure == true
                draft?.saving = false
                draft?.error = unsure ? "SoundCloud не ответил. Прежде чем создавать ещё раз, посмотрите в Библиотеке: плейлист мог появиться."
                                      : "Не получилось создать. \(error.localizedDescription)"
                if unsure { onUnsure() }
            }
        }
    }
}

/// "Добавить в плейлист ▸" of a track's menu. Its own view, so the list is read only when the menu opens.
struct AddToPlaylistMenu: View {
    let track: Track
    let book: PlaylistBook
    var body: some View { Menu { PlaylistChoices(track: track, book: book) } label: { Label("Добавить в плейлист", systemImage: "text.badge.plus") } }
}

private struct PlaylistChoices: View {
    let track: Track
    @ObservedObject var book: PlaylistBook
    var body: some View {
        Button { book.openDraft(track: track) } label: { Label("Новый плейлист…", systemImage: "plus") }
        if !book.playlists.isEmpty {
            Divider()
            ForEach(book.playlists) { p in Button { book.add(track, to: p) } label: { Label(p.title, systemImage: p.isPublic ? "music.note.list" : "lock") } }
        }
    }
}

/// The "+" of the player: puts the playing track into a playlist.
struct AddToPlaylistButton: View {
    let track: Track
    let book: PlaylistBook
    var size: CGFloat = 16
    @State private var hover = false
    var body: some View {
        Menu { PlaylistChoices(track: track, book: book) } label: {
            Image(systemName: "plus").font(.system(size: size, weight: .semibold))
                .foregroundStyle(hover ? Palette.textPrimary : Palette.textSecondary)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .frame(width: 30, height: 30)
        .onHover { hover = $0 }
        .help("Добавить в плейлист")
        .accessibilityLabel("Добавить в плейлист")
    }
}

/// The same "+" for whatever plays now.
struct AddPlayingButton: View {
    @ObservedObject var queue: QueueModel
    let book: PlaylistBook?
    var body: some View { if let book, let t = queue.current?.track { AddToPlaylistButton(track: t, book: book) } }
}

// MARK: The card "Новый плейлист"

/// The layer over the whole window; it follows the book by itself, so the pages are not redrawn when it opens.
struct NewPlaylistOverlay: View {
    @ObservedObject var book: PlaylistBook
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if book.draft != nil {
                Color.black.opacity(SQDesign.tokens.light ? 0.28 : 0.55).contentShape(Rectangle())
                    .onTapGesture { book.closeDraft() }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                NewPlaylistCard(book: book, accent: accent)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.95).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: book.draft != nil)
    }
}

struct NewPlaylistCard: View {
    @ObservedObject var book: PlaylistBook
    let accent: Color
    @FocusState private var typing: Bool

    private var d: PlaylistBook.Draft { book.draft ?? .init() }
    private var plate: CGFloat { SQDesign.look == .classic || SQDesign.look == .y2k ? 12 : SQDesign.look == .ribs ? 3 : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(text: "Новый плейлист", size: 26)
            VStack(alignment: .leading, spacing: 8) {
                TextField("", text: Binding(get: { d.title }, set: { book.draft?.title = $0; book.draft?.error = nil }),
                          prompt: Text("Название").foregroundColor(Palette.textMuted))
                    .textFieldStyle(.plain).focused($typing)
                    .font(SQDesign.look == .gothic ? .custom("Menlo", size: 14) : .sq(15)).foregroundStyle(Palette.textPrimary)
                    .onSubmit { book.create() }
                    .padding(.horizontal, 14).frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: plate, style: .continuous).fill(Palette.ink.opacity(0.06)))
                    .overlay(RoundedRectangle(cornerRadius: plate, style: .continuous).stroke(typing ? accent : Palette.divider, lineWidth: typing ? 1.5 : 1))
                if let e = d.error {
                    Text(e).font(.sq(12.5)).foregroundStyle(Palette.alarm).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    choice("Закрытый", "lock", true)
                    choice("Открытый", "globe", false)
                }
                Text(d.isPrivate ? "Виден только вам и тем, кому вы дадите ссылку." : "Виден всем в вашем профиле SoundCloud.")
                    .font(.sq(12.5)).foregroundStyle(Palette.textMuted)
            }
            if let t = d.track {
                HStack(spacing: 10) {
                    ArtworkView(url: Artwork.sized(t.artworkURL ?? t.artistAvatarURL, "t200x200"), radius: min(plate, 8)).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).font(.sq(13.5, .semibold)).foregroundStyle(Palette.textPrimary).lineLimit(1)
                        Text("Будет в нём первым").font(.sq(12)).foregroundStyle(Palette.textMuted)
                    }
                }
            }
            HStack(spacing: 10) {
                Spacer()
                ActionButton(title: "Отмена", filled: false, accent: accent) { book.closeDraft() }
                ActionButton(title: d.saving ? "Создаю…" : "Создать", accent: accent) { book.create() }
            }
        }
        .disabled(d.saving)
        .padding(26).frame(width: 440)
        .presetPanel(radius: 26, opacity: 1)
        .background(RoundedRectangle(cornerRadius: SQDesign.look == .classic ? 26 : 10, style: .continuous).fill(Palette.surface)
            .padding(6).shadow(color: Palette.shade(0.45), radius: 30, y: 14))
        .contentShape(Rectangle())
        .onAppear { typing = true }
        .accessibilityElement(children: .contain).accessibilityLabel("Новый плейлист")
    }

    private func choice(_ title: String, _ symbol: String, _ value: Bool) -> some View {
        ChoicePlate(title: title, symbol: symbol, on: d.isPrivate == value, radius: plate, accent: accent) { book.draft?.isPrivate = value }
    }
}

/// One of two answers side by side: the chosen one has the accent's frame and a filled mark.
private struct ChoicePlate: View {
    let title: String, symbol: String
    let on: Bool
    let radius: CGFloat
    let accent: Color
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                Text(title).font(.sq(14, .semibold))
                Spacer(minLength: 0)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 14)).foregroundStyle(on ? accent : Palette.textMuted)
            }
            .foregroundStyle(on || hover ? Palette.textPrimary : Palette.textSecondary)
            .padding(.horizontal, 13).frame(height: 42)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.ink.opacity(on ? 0.08 : hover ? 0.05 : 0)))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(on ? accent : Palette.divider, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}
