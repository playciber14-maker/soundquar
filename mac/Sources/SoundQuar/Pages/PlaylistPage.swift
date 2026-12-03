import SwiftUI

/// Native playlist page: header with the cover, search inside the playlist, and every track as a row.
/// A row plays its track "inside" the playlist, so the rest of the playlist follows it.
struct PlaylistPage: View {
    @ObservedObject var model: PlaylistModel
    let nav: NavigationModel
    @ObservedObject var theme: ThemeManager
    @ObservedObject var player: NowPlayingBridge
    var bottomInset: CGFloat = 0
    @FocusState private var searchFocused: Bool

    private var accent: Color { theme.effectiveAccent }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    header.id("top")
                    if let ref = model.ref { content(ref) }
                }
                .padding(.horizontal, 36)
                .padding(.top, 26)
                .padding(.bottom, 28 + bottomInset)
                .frame(maxWidth: 1100, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: model.openTick) { _, _ in proxy.scrollTo("top", anchor: .top) }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom, spacing: 26) {
            ArtworkView(url: Artwork.sized(model.ref?.artworkURL ?? model.tracks.first?.artworkURL, "t500x500"),
                        radius: TrackCard.cardRadius)
                .frame(width: 210, height: 210)
                .shadow(color: .black.opacity(SQDesign.tokens.light ? 0.15 : 0.4), radius: 18, y: 10)
            VStack(alignment: .leading, spacing: 10) {
                Button { nav.closePlaylist() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                        Text(backTitle).font(.sq(12.5, .medium))
                    }
                    .foregroundStyle(Palette.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                kicker
                PageTitle(text: model.ref?.title.isEmpty == false ? model.ref!.title : "Без названия", size: 36)
                    .lineLimit(2)
                if let s = model.ref?.subtitle, !s.isEmpty {
                    Text(s).font(.sq(15, .medium)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                Text(meta).font(.custom("Menlo", size: 12)).foregroundStyle(Palette.textMuted)
                HStack(spacing: 10) {
                    ActionButton(title: "Играть", symbol: "play.fill", accent: accent) { playAll() }
                        .disabled(model.ref?.permalinkURL == nil)
                    ActionButton(title: "Открыть на сайте", symbol: "arrow.up.right", filled: false, accent: accent) {
                        nav.openURL(model.ref?.permalinkURL)
                    }
                    .disabled(model.ref?.permalinkURL == nil)
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var kicker: some View {
        let t = model.ref?.kindTitle ?? "Плейлист"
        switch SQDesign.preset {
        case .gothic: Text("+ " + t.uppercased()).font(.custom("Menlo", size: 11)).tracking(2).foregroundStyle(Palette.textMuted)
        case .cute: Text(t.lowercased() + " <3").font(.sqLabel(13)).foregroundStyle(Palette.accent2)
        case .y2k, .glitch: PresetKicker(t)
        case .classic: Text(t.uppercased()).font(.sq(12, .semibold)).tracking(2).foregroundStyle(Palette.textMuted)
        }
    }

    private var backTitle: String {
        switch nav.playlistReturn {
        case .home: return "Главная"
        case .catalog: return "Каталог"
        case .history: return "История"
        default: return "Библиотека"
        }
    }

    private var meta: String {
        var parts = ["\(model.totalCount) \(Self.tracksWord(model.totalCount))"]
        if model.durationMs > 0 { parts.append(PlaylistParse.durationText(model.durationMs)) }
        if model.likes > 0 { parts.append("♡ \(Compact.format(model.likes))") }
        return parts.joined(separator: "  ·  ")
    }

    static func tracksWord(_ n: Int) -> String {
        let a = n % 100, b = n % 10
        if (11...14).contains(a) { return "треков" }
        if b == 1 { return "трек" }
        if (2...4).contains(b) { return "трека" }
        return "треков"
    }

    // MARK: Tracks

    @ViewBuilder private func content(_ ref: PlaylistRef) -> some View {
        switch model.state {
        case .idle, .loading:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Загружаю треки…").foregroundStyle(Palette.textSecondary) }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Text(message).font(.sq(13)).foregroundStyle(Color(hex: 0xfca5a5))
                ActionButton(title: "Повторить", symbol: "arrow.clockwise", filled: false, accent: accent) { model.open(ref) }
            }
        case .ready:
            searchField
            let shown = model.shown
            if !model.query.isEmpty && shown.isEmpty {
                Text(model.isComplete ? "В этом плейлисте такого нет." : "Пока не нашлось, догружаю остальные треки…")
                    .font(.sq(13)).foregroundStyle(Palette.textMuted)
            }
            // Rows are built as they scroll into view (a playlist can hold hundreds of tracks).
            LazyVStack(spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t, lead: String(format: "%02d", number(of: t, fallback: i)),
                             trailing: rowTrailing(t), playing: isPlaying(t)) {
                        playRow(t)
                    }
                }
            }
            if !model.isComplete {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Загружено \(model.tracks.count) из \(model.totalCount)").font(.sq(12.5)).foregroundStyle(Palette.textMuted)
                }
                .padding(.top, 6)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.textMuted)
            TextField("", text: $model.query, prompt: Text(SQDesign.preset == .gothic ? "НАЙТИ В ПЛЕЙЛИСТЕ ▸" : "Найти в плейлисте")
                .foregroundColor(Palette.textMuted))
                .focused($searchFocused)
                .textFieldStyle(.plain)
                .font(SQDesign.preset == .gothic ? .custom("Menlo", size: 14) : (SQDesign.preset == .cute ? .sqLabel(16, .regular) : .sq(15)))
                .foregroundStyle(Palette.textPrimary)
            if !model.query.isEmpty {
                Text("\(model.shown.count)").font(.custom("Menlo", size: 12)).foregroundStyle(Palette.textMuted)
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.textMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18).frame(height: 46)
        .presetPanel(radius: 23, opacity: SQDesign.preset == .classic ? 0.5 : 0.9, corners: false)
        .frame(maxWidth: 520)
    }

    /// The track's place in the whole playlist (also while the list is filtered).
    private func number(of t: Track, fallback i: Int) -> Int {
        if model.query.isEmpty { return i + 1 }
        return (model.tracks.firstIndex { $0.id == t.id } ?? i) + 1
    }

    private func rowTrailing(_ t: Track) -> String {
        var parts: [String] = []
        if t.playbackCount > 0 { parts.append("▶ \(Compact.format(t.playbackCount))") }
        parts.append(Clock.format(t.durationMs / 1000))
        return parts.joined(separator: "   ")
    }

    private func isPlaying(_ t: Track) -> Bool {
        player.state.hasTrack && (t.permalinkURL.map { u in player.state.trackURL.map { NavigationModel.samePage(u, $0) } ?? false } ?? false)
    }

    /// From the playlist's own track list on the site (the rest follows in order); if that row cannot be
    /// started, the track alone, opened inside the playlist.
    private func playRow(_ t: Track) {
        if Prefs.nativePlayback {
            if let ref = model.ref, !model.isComplete { player.playPlaylist(ref, start: t, loaded: model.tracks) { nav.openURL($0) } }
            else { player.play(t, in: model.tracks) { nav.openURL($0) } }      // the whole list is here
            return
        }
        let single = model.playURL(for: t)
        guard let row = model.rowURL(for: t) else { player.play(single) { nav.openURL($0) }; return }
        player.play(row) { _ in player.play(single) { nav.openURL($0) } }
    }

    private func playAll() {
        if Prefs.nativePlayback {
            if model.isComplete, let first = model.tracks.first { player.play(first, in: model.tracks) { nav.openURL($0) }; return }
            if let ref = model.ref { player.playPlaylist(ref) { nav.openURL($0) }; return }      // still loading: the rest joins as it arrives
        }
        player.play(model.ref?.permalinkURL) { nav.openURL($0) }
    }
}
