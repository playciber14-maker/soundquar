import SwiftUI

/// Catalog of "На рёбрах": a skeleton on film, a genre chart in every bone; the search opens the card index of results.
struct RibsCatalog: View {
    @ObservedObject var model: CatalogModel
    @ObservedObject var library: LibraryModel
    let nav: NavigationModel
    let player: NowPlayingBridge
    var bottomInset: CGFloat
    @Binding var query: String
    @Binding var filter: CatalogModel.SearchFilter
    let surprising: Bool
    let focused: FocusState<Bool>.Binding
    let surprise: () -> Void
    @AppStorage(Season.key) private var outfit = Season.Mode.season.rawValue
    @State private var lit: Int? = AppMode.previewLit

    private var dressed: Bool { Season.dressed(outfit) }
    private var ready: Bool { model.state == .ready }
    private func play(_ t: Track, in list: [Track]) { player.play(t, in: list) }
    private func name(_ c: CatalogPlaylist) -> String { c.genre ?? c.title }
    private func open(_ i: Int) { if model.charts.indices.contains(i) { nav.openPlaylist(PlaylistRef(model.charts[i])) } }
    private func hover(_ i: Int, _ h: Bool) { if h { lit = i } else if lit == i { lit = nil } }

    var body: some View {
        RibsScroll(bottomInset: bottomInset) { W in
            let w = min(W, RibsScroll<EmptyView>.most), inner = w - 72
            if model.results != .none { search(W, w) } else {
                VStack(alignment: .leading, spacing: 34) {
                    if w >= 1230 { wide(w) } else { compact(inner).padding(.horizontal, 36) }
                    if ready { below(inner).padding(.horizontal, 36) }
                }
                .frame(width: w, alignment: .leading)
            }
        }
    }

    // MARK: The skeleton

    private func wide(_ w: CGFloat) -> some View {
        let X: CGFloat = 205, Y: CGFloat = 9, k: CGFloat = 0.93, n = min(12, model.charts.count)
        func at(_ i: Int) -> CGPoint { CGPoint(x: X + Skeleton.bones[i].x * k, y: Y + Skeleton.bones[i].y * k) }
        let left = Skeleton.left.enumerated().filter { $0.element < n }, right = Skeleton.right.enumerated().filter { $0.element < n }
        var lines: [Leaders.Line] = left.map { r, i in Leaders.Line(from: at(i), to: CGPoint(x: 186, y: Skeleton.leftY[r] + 16), bend: r % 2 == 0 ? -8 : 8) }
        lines += right.map { r, i in Leaders.Line(from: at(i), to: CGPoint(x: 596, y: Skeleton.rightY[r] + 16), bend: r % 2 == 0 ? 9 : -9) }
        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                ZStack(alignment: .topLeading) {
                    HangingFilm(size: CGSize(width: 400 * k, height: 750 * k)) { SkeletonFilm(width: 400 * k, dressed: dressed, count: n, lit: $lit, open: open) }.offset(x: X, y: Y)
                    FilmClip().offset(x: X + 200 * k - 13, y: 0)
                    Leaders(lines: lines)
                    ForEach(left, id: \.element) { r, i in label(i).frame(width: 164, height: 34, alignment: .trailing).offset(x: 14, y: Skeleton.leftY[r] - 2) }
                    ForEach(right, id: \.element) { r, i in label(i).frame(width: 176, height: 34, alignment: .leading).offset(x: 604, y: Skeleton.rightY[r] - 2) }
                }
                .frame(width: 780, height: 720, alignment: .topLeading)
                more(24).padding(.leading, 36).frame(width: 760, alignment: .leading)
            }
            column(w - 840, top: true).padding(.leading, 24).padding(.top, 26)
        }
    }

    private func label(_ i: Int, _ size: CGFloat = 29) -> some View {
        GenreButton(name: name(model.charts[i]), size: size, on: lit == i, hover: { hover(i, $0) }) { open(i) }
    }

    /// Genres that got no bone.
    @ViewBuilder private func more(_ size: CGFloat) -> some View {
        if model.charts.count > 12 {
            FlowRow { ForEach(model.charts.dropFirst(12)) { c in GenreButton(name: name(c), size: size, on: false) { nav.openPlaylist(PlaylistRef(c)) } } }
        }
    }

    private func compact(_ w: CGFloat) -> some View {
        let n = min(12, model.charts.count)
        return HStack(alignment: .top, spacing: 34) {
            VStack(alignment: .leading, spacing: 2) {
                HangingFilm(size: CGSize(width: 212, height: 397.5), clips: [106]) { SkeletonFilm(width: 212, dressed: dressed, count: n, lit: $lit, open: open) }.padding(.bottom, 14)
                ForEach(0..<n, id: \.self) { i in label(i, 23).frame(maxWidth: 216, alignment: .leading) }
                ForEach(model.charts.dropFirst(12)) { c in GenreButton(name: name(c), size: 23, on: false) { nav.openPlaylist(PlaylistRef(c)) }.frame(maxWidth: 216, alignment: .leading) }
            }
            .frame(width: 216, alignment: .leading).padding(.top, 9)
            column(w - 250, top: false).padding(.top, 14)
        }
    }

    // MARK: Next to it

    private func column(_ w: CGFloat, top: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 4) {
                HandText("Каталог", top ? 76 : 60).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                IconButton(symbol: "arrow.clockwise", accent: Palette.defaultAccent) { model.refresh() }.help("Обновить")
                IconButton(symbol: "arrow.up.right", accent: Palette.defaultAccent) { nav.open(path: "/discover") }.help("Открыть на сайте").accessibilityLabel("Открыть на сайте")
            }
            .frame(height: top ? 92 : 72)
            status.padding(.top, 2)
            field(big: false).frame(width: w).padding(.top, 14)
            if ready, !model.charts.isEmpty {
                ActionButton(title: surprising ? "Ищу…" : "Удиви меня", accent: Palette.defaultAccent, action: surprise).disabled(surprising).padding(.top, 14)
            }
            if ready {
                if let p = model.showcase { showcase(p, w).padding(.top, 32) }
                taste(w).padding(.top, 34)
                if let r = model.taste.first { tasteRow(r, w, disc: min(134, max(104, (w - 54) / 4)), short: true).padding(.top, 14) }
            }
        }
        .frame(width: w, alignment: .leading)
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .idle, .loading:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Загружаю каталог SoundCloud…").font(.fira(16)) }.foregroundStyle(Palette.textSecondary)
        case .ready:
            VStack(alignment: .leading, spacing: 8) {
                Text(model.charts.isEmpty ? "Найди музыку по названию или артисту" : "Выбери жанр на снимке или найди по названию").font(.fira(16)).foregroundStyle(Palette.textSecondary)
                if model.refreshing || model.shownFrom != nil { RibsSync(refreshing: model.refreshing, shownFrom: model.shownFrom, error: model.refreshError) }
            }
        case .failed(let m): Text(m).font(.fira(16)).foregroundStyle(Palette.defaultAccent).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func showcase(_ p: CatalogPlaylist, _ w: CGFloat) -> some View {
        let likes = p.likes > 0 ? "\(Compact.format(p.likes)) \(p.likes < 1000 ? Plural.of(p.likes, "отметка", "отметки", "отметок") : "отметок") «нравится»" : ""
        let tracks = p.trackCount > 0 ? "\(p.trackCount) \(PlaylistPage.tracksWord(p.trackCount))" : ""
        return HStack(alignment: .center, spacing: 30) {
            RibsPlaylistCard(item: p, size: 206, onOpen: { nav.openPlaylist(PlaylistRef(p)) }, onPlay: { player.playPlaylist(PlaylistRef(p)) })
            VStack(alignment: .leading, spacing: 3) {
                Text(p.isAlbum ? "Альбом с витрины" : "Плейлист с витрины").font(.fira(19, bold: true)).foregroundStyle(Palette.textPrimary)
                if !p.subtitle.isEmpty { Text(p.subtitle).font(.fira(16)).lineLimit(1) }
                Text([tracks, likes].filter { !$0.isEmpty }.joined(separator: ", ")).font(.fira(16)).lineLimit(2)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { buttons(p) }
                    VStack(alignment: .leading, spacing: 4) { buttons(p) }
                }
                .padding(.top, 14)
            }
            .foregroundStyle(Palette.textPrimary).padding(.top, 24)
        }
    }
    @ViewBuilder private func buttons(_ p: CatalogPlaylist) -> some View {
        ActionButton(title: "Играть", symbol: "play.fill", accent: Palette.defaultAccent) { player.playPlaylist(PlaylistRef(p)) }
        ActionButton(title: "Список треков", filled: false, accent: Palette.defaultAccent) { nav.openPlaylist(PlaylistRef(p)) }
    }

    // MARK: From your taste

    private func taste(_ w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                FilmTitle(title: "Из твоего вкуса")
                Spacer(minLength: 8)
                if !model.taste.isEmpty { ActionButton(title: "Перемешать", symbol: "shuffle", filled: false, accent: Palette.defaultAccent) { model.shuffleTaste() }.padding(.trailing, -22) }
            }
            .frame(height: 32)
            SmallPrint(library.fingerprint == nil ? (library.state == .ready ? "Пока нет жанров, из которых можно подобрать музыку." : "Считаю ваш звуковой отпечаток…")
                       : model.taste.isEmpty ? "Для ваших жанров у SoundCloud нет чартов." : "Чарты SoundCloud под жанры твоего звукового отпечатка.")
        }
        .frame(width: w)
    }

    private func tasteRow(_ row: CatalogModel.TasteRow, _ w: CGFloat, disc: CGFloat, short: Bool) -> some View {
        let most = Double(max(1, model.taste.map(\.genre.percent).max() ?? 1)), room = short ? w - 176 : min(420, w - 400)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text(row.genre.name).font(.fira(18, bold: true)).foregroundStyle(Palette.textPrimary).lineLimit(1).frame(minWidth: short ? 94 : 126, alignment: .leading)
                BoneStrip(height: short ? 21 : 24).frame(width: max(60, room * CGFloat(Double(row.genre.percent) / most)))
                Text("\(row.genre.percent)%").font(.fira(16, bold: true)).foregroundStyle(Palette.textPrimary).fixedSize()
                if !short || row.related {
                    SmallPrint(row.related ? "Своего чарта нет, показан близкий: \(row.chart.genre ?? row.chart.title)" : "Из чарта SoundCloud «\(row.chart.genre ?? row.chart.title)»").lineLimit(1)
                }
            }
            .frame(width: w, alignment: .leading)
            shelf(w, gap: short ? 18 : 26) {
                if row.tracks.isEmpty { ForEach(0..<6, id: \.self) { _ in Circle().fill(Color(hex: 0xa9b7bd)).frame(width: disc, height: disc) } }
                ForEach(row.tracks) { t in RibsTrackCard(track: t, size: disc) { play(t, in: row.tracks) } }
            }
        }
    }

    /// A row that scrolls sideways; its shadows and rising records are not cut off.
    private func shelf<C: View>(_ w: CGFloat, gap: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { LazyHStack(alignment: .top, spacing: gap, content: c).padding(.horizontal, 12).padding(.vertical, 14) }
            .padding(.horizontal, -12).padding(.vertical, -14).frame(width: w)
    }

    private func below(_ w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 34) {
            ForEach(model.taste.dropFirst()) { tasteRow($0, w, disc: 140, short: false) }
            if !model.skippedGenres.isEmpty { SmallPrint("Нет чарта на SoundCloud: \(model.skippedGenres.joined(separator: ", ")).") }
            ForEach(model.sections) { s in
                VStack(alignment: .leading, spacing: 6) {
                    FilmTitle(title: s.title, count: s.items.count)
                    if !s.description.isEmpty { SmallPrint(s.description) }
                    shelf(w, gap: 26) {
                        ForEach(s.items) { p in RibsPlaylistCard(item: p, size: 194, onOpen: { nav.openPlaylist(PlaylistRef(p)) }, onPlay: { player.playPlaylist(PlaylistRef(p)) }) }
                    }
                    .padding(.top, 14)
                }
            }
        }
    }

    // MARK: Search

    private func field(big: Bool) -> some View {
        HStack(spacing: big ? 14 : 12) {
            Image(systemName: "magnifyingglass").font(.system(size: big ? 19 : 16, weight: .medium)).foregroundStyle(big ? Palette.defaultAccent : Palette.textSecondary)
            TextField("", text: $query, prompt: Text("Название или артист").font(.fira(big ? 20 : 16)).foregroundColor(Palette.textMuted))
                .focused(focused).textFieldStyle(.plain)
                .font(big ? PencilTitle.hand(query.isEmpty ? "а" : query, 38) : .fira(16)).foregroundStyle(big ? Palette.defaultAccent : Palette.textPrimary)
                .onSubmit { model.search(query, filter: filter) }
                .accessibilityLabel("Поиск по названию или артисту")
            if !query.isEmpty || big {
                Button { query = ""; model.clearSearch() } label: { Image(systemName: "xmark").font(.system(size: big ? 14 : 12, weight: .semibold)).frame(width: 34, height: 34).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Palette.textPrimary).help("Закрыть поиск").accessibilityLabel("Закрыть поиск")
            }
        }
        .padding(.leading, big ? 20 : 18).padding(.trailing, big ? 20 : 8).frame(height: big ? 64 : 48)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: RibsColor.well)))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: big ? RibsColor.ink : RibsColor.railEdge), lineWidth: big ? 2 : 1))
    }

    private func search(_ W: CGFloat, _ w: CGFloat) -> some View {
        let inner = w - 72
        return VStack(alignment: .leading, spacing: 0) {
            field(big: true).frame(width: min(760, inner)).padding(.leading, (W - w) / 2 + 36).padding(.top, 28)
            DividerTabs(tabs: CatalogModel.SearchFilter.allCases.map { ($0, $0.rawValue, nil) },
                        selection: Binding(get: { filter }, set: { f in
                            filter = f
                            if !query.trimmingCharacters(in: .whitespaces).isEmpty { model.search(query, filter: f) }
                        }), inset: (W - w) / 2 + 18) { EmptyView() }
                .padding(.top, 20)
            found(inner).frame(width: inner, alignment: .leading).padding(.leading, (W - w) / 2 + 36).padding(.top, 26)
        }
        .frame(width: W, alignment: .leading)
    }

    @ViewBuilder private func found(_ w: CGFloat) -> some View {
        switch model.results {
        case .none: EmptyView()
        case .loading: DevelopingFilm().frame(width: w, alignment: .center).padding(.top, 30)
        case .failed(let m): Text(m).font(.fira(16)).foregroundStyle(Palette.defaultAccent)
        case .tracks(let list):
            if list.isEmpty { nothing(w) } else { RibsShelfGrid(items: list, width: w) { t, s in RibsTrackCard(track: t, size: s) { play(t, in: list) } } }
        case .playlists(let list):
            if list.isEmpty { nothing(w) } else {
                RibsShelfGrid(items: list, width: w, size: filter == .albums ? 176 : 240, gap: filter == .albums ? 44 : 40, most: filter == .albums ? 200 : 270, down: 34) { p, s in
                    RibsPlaylistCard(item: p, size: s, onOpen: { nav.openPlaylist(PlaylistRef(p)) }, onPlay: { player.playPlaylist(PlaylistRef(p)) })
                }
            }
        case .users(let list):
            if list.isEmpty { nothing(w) } else { RibsShelfGrid(items: list, width: w) { a, s in RibsArtistCard(artist: a, size: s) { nav.openURL(a.permalinkURL) } } }
        }
    }

    private func nothing(_ w: CGFloat) -> some View {
        VStack(spacing: 18) {
            FishFilm(width: min(380, w * 0.6))
            VStack(spacing: 4) {
                HandText("Ничего не нашлось", 40)
                Text("Попробуй другие слова или другую вкладку.").font(.fira(16)).foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(width: w).padding(.top, 34)
    }
}

/// While the answer is on its way: a film develops from top to bottom.
struct DevelopingFilm: View {
    @EnvironmentObject private var motion: MotionGate
    @State private var down = false
    var body: some View {
        VStack(spacing: 16) {
            HangingFilm(size: CGSize(width: 150, height: 176)) {
                ZStack(alignment: .top) {
                    Color(hex: 0xa9b7bd)
                    FilmPicture(["chest"]).frame(width: 150, height: 176)
                        .mask(alignment: .top) { Rectangle().frame(height: motion.running ? (down ? 176 : 8) : 110) }
                }
            }
            Text("Ищу…").font(.fira(16)).foregroundStyle(Palette.textSecondary)
        }
        .onAppear { if motion.running { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { down = true } } }
        .accessibilityElement(children: .ignore).accessibilityLabel("Ищу")
    }
}
