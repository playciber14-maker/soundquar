import SwiftUI

/// Native Catalog page. Everything on it comes from SoundCloud's own Discover data, its genre charts
/// and its search, shown in the same style as the Library.
struct CatalogPage: View {
    @ObservedObject var model: CatalogModel
    @ObservedObject var library: LibraryModel
    // Not observed: pages only call it. Observing it re-drew every kept page on each page switch (2026-11-27).
    let nav: NavigationModel
    @ObservedObject var theme: ThemeManager
    let player: NowPlayingBridge
    var bottomInset: CGFloat = 0

    @State private var query = ""
    @State private var filter: CatalogModel.SearchFilter = .tracks
    @State private var surprising = false
    @FocusState private var searchFocused: Bool

    private var accent: Color { theme.effectiveAccent }
    private static let tasteColors: [UInt32] = [0xef5350, 0xf59e0b, 0xb44cf0, 0x6366f1, 0x22c55e]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                hero
                searchBlock
                if model.results == .none, model.state == .ready {
                    if let s = model.showcase { showcaseCard(s) }
                    tasteBlock
                    if !model.charts.isEmpty { chartsBlock }
                    ForEach(model.sections) { section in
                        playlistShelf(section)
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 28)
            .padding(.bottom, 28 + bottomInset)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            model.loadIfNeeded()
            library.loadIfNeeded()          // the taste block needs the sound fingerprint
            model.setFingerprint(library.fingerprint)
        }
        .onChange(of: library.fingerprint) { _, fp in model.setFingerprint(fp) }
        // (@Published sends before the value is stored, hence the async hop)
        .onReceive(nav.$catalogSearchTick.dropFirst()) { _ in focusSearch() }
        .onReceive(nav.$catalogQuery.dropFirst()) { _ in DispatchQueue.main.async { runTopBarQuery() } }
        .onAppear { runTopBarQuery() }
    }

    /// Focus the search field now and once more after the page has faded in (a page opened just now).
    private func focusSearch() {
        searchFocused = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { searchFocused = true }
    }

    private func play(_ url: URL?) { player.play(url) { nav.openURL($0) } }
    /// A whole playlist, album, mix or chart (the app's own player when it is on, the site's player otherwise).
    private func playPlaylist(_ r: PlaylistRef) { player.playPlaylist(r) { nav.openURL($0) } }
    /// Plays `t` and then the rest of `list` (the app's own player; the site's player when that is off).
    private func play(_ t: Track, in list: [Track]) { player.play(t, in: list) { nav.openURL($0) } }

    private func runTopBarQuery() {
        guard let q = nav.takeCatalogQuery() else { return }
        query = q
        model.search(q, filter: filter)
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                switch SQDesign.preset {
                case .gothic:
                    Text("+ DISCOVER · ОТКРЫВАЙ НОВОЕ").font(.custom("Menlo", size: 11)).tracking(2).foregroundStyle(Palette.textMuted)
                    Text("Catalog").font(.sqTitle(42)).foregroundStyle(Palette.textPrimary)
                case .cute:
                    Text("открывай новое ^_^").font(.sqLabel(13)).foregroundStyle(Palette.accent2)
                    Text("каталог").font(.sqTitle(40)).foregroundStyle(Palette.textPrimary)
                case .y2k, .glitch:
                    PresetKicker("Открывай новое")
                    PageTitle(text: "Каталог", size: 40)
                case .classic:
                    Text("ОТКРЫВАЙ НОВОЕ").font(.sq(12, .semibold)).tracking(2).foregroundStyle(Palette.textSecondary)
                    Text("Каталог").font(.sqTitle(40)).foregroundStyle(Palette.textPrimary)
                }
                status
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 10) {
                if model.state == .ready, !model.charts.isEmpty {
                    ActionButton(title: surprising ? "Ищу…" : "Удиви меня", symbol: "dice.fill", accent: accent, action: surprise)
                        .disabled(surprising)
                }
                HStack(spacing: 6) {
                    IconButton(symbol: "arrow.clockwise", accent: accent) { model.refresh() }.help("Обновить")
                    IconButton(symbol: "arrow.up.right", accent: accent) { nav.open(path: "/discover") }.help("Открыть на сайте")
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Загружаю каталог SoundCloud…").font(.sq(12.5, .medium))
            }
            .foregroundStyle(Palette.textSecondary)
        case .ready:
            VStack(alignment: .leading, spacing: 10) {
                // Real numbers from the site's answer, nothing invented.
                Text("\(model.sections.count) ПОДБОРОК · \(model.charts.count) ЖАНРОВЫХ ЧАРТОВ")
                    .font(.custom("Menlo", size: 11.5)).tracking(1.2).foregroundStyle(Palette.textMuted)
                if model.refreshing || model.shownFrom != nil {
                    SyncPill(refreshing: model.refreshing, shownFrom: model.shownFrom, error: model.refreshError)
                }
            }
        case .failed(let message):
            Text(message).font(.sq(13)).foregroundStyle(Color(hex: 0xfca5a5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func surprise() {
        surprising = true
        Task {
            let t = await model.surprise()
            surprising = false
            if let t { play(t, in: [t]) }
        }
    }

    // MARK: Search

    private var searchBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.textMuted)
                TextField("", text: $query, prompt: Text(SQDesign.preset == .gothic ? "НАЗВАНИЕ ИЛИ АРТИСТ ▸" : "Поиск по названию или артисту")
                    .foregroundColor(Palette.textMuted))
                    .focused($searchFocused)
                    .textFieldStyle(.plain)
                    .font(SQDesign.preset == .gothic ? .custom("Menlo", size: 14) : (SQDesign.preset == .cute ? .sqLabel(16, .regular) : .sq(15)))
                    .foregroundStyle(Palette.textPrimary)
                    .onSubmit { model.search(query, filter: filter) }
                if !query.isEmpty {
                    Button { query = ""; model.clearSearch() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18).frame(height: 50)
            .presetPanel(radius: 25, opacity: SQDesign.preset == .classic ? 0.5 : 0.9, corners: false)

            PresetTabs(tabs: CatalogModel.SearchFilter.allCases.map { ($0, $0.rawValue, nil) },
                       selection: Binding(get: { filter }, set: { f in
                           filter = f
                           if !query.trimmingCharacters(in: .whitespaces).isEmpty { model.search(query, filter: f) }
                       }), accent: accent)

            searchResults
        }
    }

    @ViewBuilder private var searchResults: some View {
        switch model.results {
        case .none: EmptyView()
        case .loading:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Ищу…").foregroundStyle(Palette.textSecondary) }
        case .failed(let m):
            Text(m).font(.sq(13)).foregroundStyle(Color(hex: 0xfca5a5))
        case .tracks(let list):
            if list.isEmpty { nothingFound } else {
                grid { ForEach(list) { t in TrackCard(track: t, accent: accent, size: 170) { play(t, in: list) } } }
            }
        case .playlists(let list):
            if list.isEmpty { nothingFound } else {
                grid { ForEach(list) { p in CatalogPlaylistCard(item: p, accent: accent, size: 170, onOpen: { nav.openPlaylist(PlaylistRef(p)) },
                                                                    onPlay: { playPlaylist(PlaylistRef(p)) }) } }
            }
        case .users(let list):
            if list.isEmpty { nothingFound } else {
                grid { ForEach(list) { a in ArtistCard(artist: a) { nav.openURL(a.permalinkURL) } } }
            }
        }
    }

    private var nothingFound: some View {
        Text("Ничего не нашлось.").font(.sq(14)).foregroundStyle(Palette.textMuted)
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 190), spacing: 18, alignment: .top)],
                  alignment: .leading, spacing: 22, content: content)
    }

    // MARK: Showcase

    private func showcaseCard(_ p: CatalogPlaylist) -> some View {
        HStack(alignment: .center, spacing: 28) {
            HeroCover(url: Artwork.sized(p.artworkURL, "t500x500"), accent: accent).frame(width: 190, height: 190)
            VStack(alignment: .leading, spacing: 10) {
                Text(p.isAlbum ? "АЛЬБОМ · ВИТРИНА" : "ПЛЕЙЛИСТ · ВИТРИНА").font(.custom("Menlo", size: 11.5)).tracking(1.6)
                    .foregroundStyle(accent)
                Text(p.title).font(.sqDisplay(30, .bold)).foregroundStyle(Palette.textPrimary).lineLimit(2)
                if !p.subtitle.isEmpty {
                    Text(p.subtitle).font(.sq(15)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                Text(playlistMeta(p)).font(.custom("Menlo", size: 12)).foregroundStyle(Palette.textMuted)
                HStack(spacing: 10) {
                    ActionButton(title: "Играть", symbol: "play.fill", accent: accent) { playPlaylist(PlaylistRef(p)) }
                    ActionButton(title: "Список треков", symbol: "list.bullet", filled: false, accent: accent) {
                        nav.openPlaylist(PlaylistRef(p))
                    }
                }
                .padding(.top, 6)
            }
            Spacer()
        }
        .padding(26)
        .presetPanel(radius: 30, opacity: SQDesign.preset == .classic ? 0.5 : 0.9)
    }

    private func playlistMeta(_ p: CatalogPlaylist) -> String {
        var parts: [String] = []
        if p.trackCount > 0 { parts.append("\(p.trackCount) треков") }
        if p.likes > 0 { parts.append("♡ \(Compact.format(p.likes))") }
        return parts.joined(separator: " · ")
    }

    // MARK: From your taste

    @ViewBuilder private var tasteBlock: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                PresetSectionTitle(title: "Из твоего вкуса", subtitle: "Чарты SoundCloud под жанры твоего звукового отпечатка.")
                Spacer()
                if !model.taste.isEmpty {
                    ActionButton(title: "Перемешать", symbol: "shuffle", filled: false, accent: accent) { model.shuffleTaste() }
                }
            }
            if library.fingerprint == nil {
                Text(library.state == .ready ? "Пока нет жанров, из которых можно подобрать музыку."
                                             : "Считаю ваш звуковой отпечаток…")
                    .font(.sq(13)).foregroundStyle(Palette.textMuted)
            } else if model.taste.isEmpty {
                Text("Для ваших жанров у SoundCloud нет чартов.").font(.sq(13)).foregroundStyle(Palette.textMuted)
            }
            ForEach(Array(model.taste.enumerated()), id: \.element.id) { i, row in
                tasteRow(row, color: Palette.tone(Self.tasteColors[i % Self.tasteColors.count]))
            }
            if !model.skippedGenres.isEmpty {
                Text("Нет чарта на SoundCloud: \(model.skippedGenres.joined(separator: ", ")).")
                    .font(.sq(12)).foregroundStyle(Palette.textMuted)
            }
        }
    }

    private func tasteRow(_ row: CatalogModel.TasteRow, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(row.genre.name).font(.sq(15, .semibold)).foregroundStyle(Palette.textPrimary)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Palette.ink.opacity(0.07))
                        Rectangle().fill(color)
                            .frame(width: max(8, g.size.width * CGFloat(row.genre.percent) / 100))
                    }
                }
                .frame(height: SQDesign.preset == .classic ? 8 : 10)
                .clipShape(RoundedRectangle(cornerRadius: SQDesign.preset == .classic ? 4 : 0))
                .overlay { if SQDesign.preset == .cute { Rectangle().stroke(Palette.ornament, lineWidth: 2) } }
                Text("\(row.genre.percent)%").font(.custom("Menlo", size: 13)).foregroundStyle(Palette.textPrimary)
                    .frame(width: 44, alignment: .trailing)
            }
            Text(row.related ? "Чарта «\(row.genre.name)» на SoundCloud нет, поэтому показан близкий: \(row.chart.genre ?? row.chart.title)"
                             : "Из чарта SoundCloud «\(row.chart.genre ?? row.chart.title)»")
                .font(.sq(12)).foregroundStyle(Palette.textMuted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    if row.tracks.isEmpty {
                        ForEach(0..<6, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: TrackCard.cardRadius, style: .continuous).fill(Palette.ink.opacity(0.05))
                                .frame(width: 150, height: 150)
                        }
                    }
                    ForEach(row.tracks) { t in TrackCard(track: t, accent: accent, size: 150) { play(t, in: row.tracks) } }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: Genre charts

    private var chartsBlock: some View {
        VStack(alignment: .leading, spacing: 16) {
            PresetSectionTitle(title: "Тренды по жанрам", count: model.charts.count)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 220), spacing: 12)], spacing: 12) {
                ForEach(model.charts) { c in
                    ChartTile(chart: c, open: false, accent: accent) {
                        nav.openPlaylist(PlaylistRef(c))
                    }
                }
            }
        }
    }

    // MARK: Site selections

    private func playlistShelf(_ s: CatalogSection) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            PresetSectionTitle(title: s.title, subtitle: s.description.isEmpty ? nil : s.description, count: s.items.count)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 18) {
                    ForEach(s.items) { p in CatalogPlaylistCard(item: p, accent: accent, onOpen: { nav.openPlaylist(PlaylistRef(p)) },
                                                         onPlay: { playPlaylist(PlaylistRef(p)) }) }
                }
                .padding(.vertical, 4)
            }
        }
    }

}

/// A Catalog playlist, album or SoundCloud-made playlist.
struct CatalogPlaylistCard: View {
    let item: CatalogPlaylist
    let accent: Color
    var size: CGFloat = 190
    let onOpen: () -> Void
    var onPlay: (() -> Void)? = nil
    @State private var hover = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    ArtworkView(url: Artwork.sized(item.artworkURL), radius: TrackCard.cardRadius)
                        .frame(width: size, height: size)
                        .overlay {
                            switch SQDesign.preset {
                            case .gothic: Rectangle().stroke(Color(white: hover ? 1 : 0.3), lineWidth: 1)
                            case .cute: PixelRect(step: 5).stroke(Palette.ornament, lineWidth: 2)
                            case .y2k: RoundedRectangle(cornerRadius: TrackCard.cardRadius, style: .continuous)
                                .stroke(Palette.ornament, lineWidth: hover ? 3 : 2)
                            case .glitch: Rectangle().stroke(Palette.defaultAccent.opacity(hover ? 1 : 0.3), lineWidth: 1)
                            case .classic: EmptyView()
                            }
                        }
                        .shadow(color: SQDesign.preset == .glitch ? Palette.accent2.opacity(hover ? 0.7 : 0.3) : .black.opacity(SQDesign.preset == .y2k ? 0.12 : 0.35), radius: 14, y: 8)
                        .overlay(alignment: .topLeading) {
                            if item.isAlbum { Chip(text: "АЛЬБОМ", symbol: "opticaldisc").padding(10) }
                        }
                    if item.trackCount > 0 { Chip(text: "\(item.trackCount)", symbol: "music.note.list").padding(10) }
                }
                .scaleEffect(hover ? 1.02 : 1)
                Text(item.title.isEmpty ? "Без названия" : item.title)
                    .font(.sq(14, .semibold)).foregroundStyle(Palette.textPrimary).lineLimit(1)
                Text(item.subtitle)
                    .font(.sq(12.5)).foregroundStyle(Palette.textMuted).lineLimit(1)
            }
            .frame(width: size, alignment: .leading)
        }
        .buttonStyle(.plain)
        // Outside the card's own button (a button inside a button's label does not reliably get the click).
        .overlay(alignment: .topLeading) {
            if hover, let onPlay {
                CoverPlayButton(accent: accent, action: onPlay).padding(.leading, 10).padding(.top, size - 56)
            }
        }
        .pageHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// A genre chart tile in the Catalog: inverts when open (Готика), pixel tile (Creepy cute), glass (Классика).
struct ChartTile: View {
    let chart: CatalogPlaylist
    let open: Bool
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ArtworkView(url: Artwork.sized(chart.artworkURL, "t200x200"), radius: TrackCard.cardRadius).frame(width: 40, height: 40)
                Text(SQDesign.preset == .gothic ? (chart.genre ?? chart.title).uppercased() : (chart.genre ?? chart.title))
                    .font(SQDesign.preset == .gothic ? .custom("Menlo", size: 12.5).weight(.bold) : (SQDesign.preset == .cute ? .sqLabel(15, .medium) : .sq(14, .semibold)))
                    .foregroundStyle(SQDesign.preset == .gothic && open ? Color.black : Palette.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
                if open { Image(systemName: "chevron.down").font(.sq(11, .bold)).foregroundStyle(SQDesign.preset == .gothic ? Color.black : Palette.textSecondary) }
            }
            .padding(8)
            .background(background)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { hover = $0 }
    }

    @ViewBuilder private var background: some View {
        switch SQDesign.preset {
        case .gothic:
            Rectangle().fill(open ? Color.white : Palette.ink.opacity(hover ? 0.08 : 0.03))
                .overlay(Rectangle().stroke(Color(white: hover || open ? 0.8 : 0.25), lineWidth: 1))
        case .cute:
            PixelRect(step: 3).fill(open ? accent : (hover ? Color(hex: 0xffb3d1).opacity(0.5) : Palette.surface))
                .overlay(PixelRect(step: 3).stroke(Palette.ornament, lineWidth: 2))
        case .y2k:
            if open { AquaGloss(color: accent, radius: 16) }
            else { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(hover ? 1 : 0.8))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.ornament, lineWidth: hover ? 2 : 1.5)) }
        case .glitch:
            Rectangle().fill(open ? accent.opacity(0.2) : Palette.ink.opacity(hover ? 0.08 : 0.03))
                .overlay(Rectangle().stroke(open || hover ? accent : accent.opacity(0.3), lineWidth: 1))
        case .classic:
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(open ? accent.opacity(0.35) : Palette.ink.opacity(hover ? 0.08 : 0.05))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(open ? accent.opacity(0.7) : Palette.ink.opacity(0.07), lineWidth: 1))
        }
    }
}
