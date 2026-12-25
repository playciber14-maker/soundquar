import SwiftUI

/// Library of "На рёбрах": your hand on film, a genre in every finger, lit as far as you listen to it; below, the card index.
struct RibsLibrary: View {
    @ObservedObject var model: LibraryModel
    let nav: NavigationModel
    let player: NowPlayingBridge
    @Binding var tab: LibraryPage.Tab
    var bottomInset: CGFloat
    @AppStorage(Season.key) private var outfit = Season.Mode.season.rawValue
    @State private var lit: Int? = AppMode.previewLit                      // the finger under the pointer or of the genre under it

    private var dressed: Bool { Season.dressed(outfit) }
    private func play(_ t: Track, in list: [Track]) { player.play(t, in: list) }

    var body: some View {
        RibsScroll(bottomInset: bottomInset) { W in
            let w = min(W, RibsScroll<EmptyView>.most), inner = w - 72
            if model.state == .ready && tab != .overview {
                VStack(spacing: 0) {
                    tabs(W, w, buttons: true).padding(.top, 14)
                    shelf(inner).frame(width: inner, alignment: .leading).padding(.top, 28)
                }
            } else {
                VStack(spacing: 0) {
                    if w >= 1230 { wide(w) } else { compact(inner).padding(.horizontal, 36) }
                    if model.state == .ready {
                        tabs(W, w, buttons: false).padding(.top, w >= 1230 ? 0 : 26)
                        overview(inner).frame(width: inner, alignment: .leading).padding(.top, 14)
                    }
                }
            }
        }
    }

    private func tabs(_ W: CGFloat, _ w: CGFloat, buttons: Bool) -> some View {
        DividerTabs(tabs: [
            (LibraryPage.Tab.overview, "Обзор", nil),
            (.likes, "Лайки", model.likedCount > 0 ? model.likedCount : nil),
            (.playlists, "Плейлисты", model.ownPlaylists.count + model.likedPlaylists.count),
            (.albums, "Альбомы", model.likedAlbums.count),
            (.artists, "Артисты", model.artists.count),
        ], selection: $tab, inset: (W - w) / 2 + 18) {
            if buttons {
                HStack(spacing: 4) {
                    if w > 900, model.refreshing || model.shownFrom != nil { RibsSync(refreshing: model.refreshing, shownFrom: model.shownFrom, error: model.refreshError).padding(.trailing, 8) }
                    pageButtons
                }
            }
        }
    }

    private var pageButtons: some View {
        HStack(spacing: 4) {
            IconButton(symbol: "arrow.clockwise", accent: Palette.defaultAccent) { model.refresh() }.help("Обновить")
            IconButton(symbol: "arrow.up.right", accent: Palette.defaultAccent) { nav.open(path: "/you/library") }.help("Открыть на сайте").accessibilityLabel("Открыть на сайте")
        }
    }

    // MARK: The hand

    /// A genre and its finger. The longest finger gets the biggest share: middle, index, ring, thumb, little one.
    struct Finger: Equatable, Identifiable { let id: Int; let name: String; let percent: Int; let share: Double }
    static func fingers(_ fp: GenreFingerprint?) -> [Finger] {
        let own = (fp?.shares ?? []).filter { !$0.isOther }.prefix(5)
        let top = Double(max(1, own.map(\.percent).max() ?? 1))
        return zip([2, 1, 3, 0, 4], own).map { Finger(id: $0, name: $1.name, percent: $1.percent, share: Double($1.percent) / top) }
    }
    /// Finger tips and the forearm on the film, 0...1.
    static let tips: [CGPoint] = {
        let at: [(CGFloat, CGFloat)] = [(7, 50), (24, 14), (46, 9), (65, 14), (81, 30), (61, 122)]
        return at.map { p in CGPoint(x: p.0 * 2.75 / 280, y: (p.1 * 2.75 + 14) / 400) }
    }()

    private func hand(_ size: CGSize) -> some View {
        let film = dressed ? ["hand", "hand-ball"] : ["hand"]
        return ZStack {
            FilmPicture(film)
            ForEach(Self.fingers(model.fingerprint)) { f in
                let tint = dressed ? FilmTint.bulb(f.id) : .red, i = f.id, share = f.share
                Developed("finger \(i) \(RibsFilm.fingerEnd(share)) \(tint.rawValue) \(film.count)") { RibsFilm.finger(i, share: share, tint: tint, film) }
                    .opacity(lit == nil || lit == f.id ? 1 : 0.18).animation(.easeOut(duration: 0.16), value: lit)
            }
        }
        .frame(width: size.width, height: size.height)
        .onContinuousHover { p in
            guard case .active(let at) = p, !ScrollActivity.active else { if lit != nil { lit = nil }; return }
            let f = RibsFilm.finger(at: CGPoint(x: at.x / size.width, y: at.y / size.height)).flatMap { k in Self.fingers(model.fingerprint).contains { $0.id == k } ? k : nil }
            if f != lit { lit = f }
        }
    }

    private func label(_ f: Finger, _ size: CGFloat = 29) -> some View {
        GenreLabel(name: f.name, share: f.percent, size: size)
            .opacity(lit == nil || lit == f.id ? 1 : 0.4).animation(.easeOut(duration: 0.16), value: lit)
            .contentShape(Rectangle()).onHover { h in if h { lit = f.id } else if lit == f.id { lit = nil } }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(f.name), \(f.percent) процентов")
    }

    private func wide(_ w: CGFloat) -> some View {
        let X: CGFloat = 272, Y: CGFloat = 9, size = CGSize(width: 252, height: 360), right = w - 492
        let at: [(end: CGPoint, y: CGFloat, left: Bool, bend: CGFloat)] = [
            (CGPoint(x: 244, y: 212), 196, true, -8), (CGPoint(x: 244, y: 100), 84, true, -12), (CGPoint(x: 560, y: 56), 38, false, 12),
            (CGPoint(x: 560, y: 112), 94, false, 8), (CGPoint(x: 560, y: 168), 150, false, 6), (CGPoint(x: 560, y: 318), 300, false, -10)]
        let own = Self.fingers(model.fingerprint), other = model.fingerprint?.shares.first(where: \.isOther)
        func tip(_ i: Int) -> CGPoint { CGPoint(x: X + Self.tips[i].x * size.width, y: Y + Self.tips[i].y * size.height) }
        var lines: [Leaders.Line] = own.map { f in Leaders.Line(from: tip(f.id), to: at[f.id].end, bend: at[f.id].bend) }
        if other != nil { lines.append(Leaders.Line(from: tip(5), to: at[5].end, bend: at[5].bend, red: false)) }
        return ZStack(alignment: .topLeading) {
            HangingFilm(size: size, clips: []) { hand(size) }.offset(x: X, y: Y)
            FilmClip().offset(x: X + size.width / 2 - 13, y: 0)
            Leaders(lines: lines)
            ForEach(own) { f in
                let p = at[f.id]
                label(f).frame(width: p.left ? 220 : right - 588, height: 34, alignment: p.left ? .trailing : .leading)
                    .offset(x: p.left ? 18 : 568, y: p.y - 6)
            }
            if let other { GenreLabel(name: other.name, share: other.percent).frame(width: right - 588, height: 34, alignment: .leading).offset(x: 568, y: 294) }
            note.frame(width: w - 636, alignment: .leading).offset(x: 600, y: 350)
            greeting(54).frame(width: 456, alignment: .leading).offset(x: right, y: 20)
            month.offset(x: right + 4, y: 262)
        }
        .frame(width: w, height: 386, alignment: .topLeading)
    }

    private func compact(_ w: CGFloat) -> some View {
        let size = CGSize(width: 196, height: 280), own = Self.fingers(model.fingerprint)
        return HStack(alignment: .top, spacing: 34) {
            VStack(alignment: .leading, spacing: 3) {
                HangingFilm(size: size, clips: [98]) { hand(size) }.padding(.bottom, 12)
                ForEach(own.sorted { $0.percent > $1.percent }) { label($0, 23).frame(maxWidth: 216, alignment: .leading) }
                if let o = model.fingerprint?.shares.first(where: \.isOther) { GenreLabel(name: o.name, share: o.percent, size: 23).frame(maxWidth: 216, alignment: .leading) }
            }
            .frame(width: 216, alignment: .leading).padding(.top, 9)
            VStack(alignment: .leading, spacing: 24) {
                greeting(48)
                month
                note
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 22)
        }
        .frame(width: w)
    }

    private func greeting(_ z: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HandText(LibraryPage.greeting() + (model.profile == nil ? "" : ","), z).frame(height: z * 1.11)
            if let p = model.profile { HandText(p.username, z).frame(height: z * 1.11) }
            status.padding(.top, 12).padding(.leading, 4)
            HStack(spacing: 4) {
                if model.state == .ready, model.randomLikedTrack() != nil {
                    ActionButton(title: "Играть твой звук", symbol: "shuffle", accent: Palette.defaultAccent) { if let t = model.randomLikedTrack() { play(t, in: model.likedPool) } }
                }
                pageButtons
            }
            .padding(.top, 14).padding(.leading, 4)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var status: some View {
        switch model.state {
        case .idle, .loading:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Загружаю вашу музыку…").font(.fira(16)) }.foregroundStyle(Palette.textSecondary)
        case .ready: RibsSync(refreshing: model.refreshing, shownFrom: model.shownFrom, error: model.refreshError)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message).font(.fira(16)).foregroundStyle(Palette.defaultAccent).fixedSize(horizontal: false, vertical: true)
                ActionButton(title: "Открыть soundcloud.com", symbol: "arrow.up.right", filled: false, accent: Palette.defaultAccent) { nav.open(path: "/") }.padding(.leading, -22)
            }
        }
    }

    @ViewBuilder private var note: some View {
        if let fp = model.fingerprint, !fp.shares.isEmpty {
            SmallPrint("По \(fp.totalTracks - fp.unspecified) трекам с жанром (лайки и история)." + (fp.unspecified > 0 ? " Ещё \(fp.unspecified) без жанра не считаются." : "")).lineLimit(2)
        } else if model.state == .ready { SmallPrint("Пока не из чего считать: нет лайков и прослушиваний с жанром.") } else if model.state == .loading { SmallPrint("Считаю жанры…") }
    }

    /// The last days as vertebrae, the more music the taller.
    @ViewBuilder private var month: some View {
        let m = model.month
        if model.state == .ready {
            HStack(spacing: 20) {
                let days = Array(m.perDay.suffix(max(7, min(30, m.spanDays)))), most = Double(max(1, days.max() ?? 1)), step = min(18, 166 / CGFloat(max(1, days.count)))
                HStack(spacing: 0) {
                    ForEach(days.indices, id: \.self) { i in
                        FilmPicture(["day"], look: .cut).frame(width: step * 1.06, height: max(9, 74 * CGFloat(Double(days[i]) / most))).opacity(days[i] > 0 ? 1 : 0.35).frame(width: step)
                    }
                }
                .frame(width: 166, height: 80, alignment: .leading).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.spanDays >= 25 ? "Твой месяц в музыке" : "Недавно в музыке").font(.fira(16, bold: true))
                    if m.plays == 0 { Text("За 30 дней в истории нет прослушиваний").font(.fira(16)).fixedSize(horizontal: false, vertical: true) } else {
                        Text("\(m.plays) \(Plural.plays(m.plays))\(m.spanDays >= 25 ? "" : " за \(m.spanDays) \(Plural.days(m.spanDays))"), \(m.minutes) мин").font(.fira(16)).lineLimit(1).minimumScaleFactor(0.85)
                        if let a = m.topArtist { Text("Чаще всего: \(a)").font(.fira(16)).lineLimit(1) }
                    }
                }
                .foregroundStyle(Palette.textPrimary)
            }
        }
    }

    // MARK: Overview

    @ViewBuilder private func overview(_ w: CGFloat) -> some View {
        let now = Date(), fresh = model.fresh
        VStack(alignment: .leading, spacing: 34) {
            VStack(alignment: .leading, spacing: 16) {
                FilmTitle(title: "Свежее от подписок", count: fresh.isEmpty ? nil : fresh.count).help("Собственные треки тех, на кого вы подписаны, за 2 месяца (без репостов).")
                if model.freshLoading && fresh.isEmpty {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Смотрю новые треки у \(min(model.artists.count, FreshFeed.maxArtists)) артистов…").font(.fira(16)) }.foregroundStyle(Palette.textSecondary)
                } else if let first = fresh.first {
                    HStack(alignment: .top, spacing: 14) {
                        RibsTrackCard(track: first, size: 184, detail: "\(first.artist), \(Plural.ago(first.releaseDate(now: now), now))") { play(first, in: fresh) }.frame(width: 230, alignment: .leading)
                        VStack(spacing: 0) {
                            ForEach(fresh.dropFirst().prefix(5)) { t in
                                RibsTrackRow(track: t, trailing: Plural.ago(t.releaseDate(now: now), now), disc: 38) { play(t, in: fresh) }
                            }
                        }
                    }
                } else { empty("У ваших подписок за 2 месяца новых треков нет.") }
            }
            if !model.recent.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    FilmTitle(title: "Недавнее")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 26) { ForEach(model.recent) { t in RibsTrackCard(track: t, size: 150) { play(t, in: model.recent) } } }.padding(.bottom, 14).padding(.horizontal, 12)
                    }
                    .padding(.horizontal, -12)
                }
            }
        }
    }

    // MARK: The other tabs

    private func empty(_ text: String) -> some View { Text(text).font(.fira(16)).foregroundStyle(Palette.textSecondary) }

    @ViewBuilder private func shelf(_ w: CGFloat) -> some View {
        switch tab {
        case .overview: EmptyView()
        case .likes:
            VStack(alignment: .leading, spacing: 18) {
                if model.likedCount > model.liked.count { SmallPrint("Показаны последние \(model.liked.count) из \(model.likedCount).") }
                if model.liked.isEmpty { empty("Лайков пока нет.") }
                RibsShelfGrid(items: model.liked, width: w) { t, s in RibsTrackCard(track: t, size: s) { play(t, in: model.liked) } }
            }
        case .playlists:
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    FilmTitle(title: "Ваши плейлисты", count: model.ownPlaylists.count)
                    Spacer()
                    if let book = player.trackActions.playlists {
                        ActionButton(title: "Новый плейлист", symbol: "plus", filled: false) { book.openDraft() }
                    }
                }
                if model.ownPlaylists.isEmpty { empty("Своих плейлистов пока нет.") } else { envelopes(model.ownPlaylists, w).padding(.bottom, 26) }
                if !model.likedPlaylists.isEmpty { FilmTitle(title: "Любимые плейлисты", count: model.likedPlaylists.count); envelopes(model.likedPlaylists, w) }
            }
        case .albums:
            if model.likedAlbums.isEmpty { empty("Любимых альбомов пока нет.") } else { envelopes(model.likedAlbums, w, album: true) }
        case .artists:
            if model.artists.isEmpty { empty("Подписок пока нет.") } else {
                RibsShelfGrid(items: model.artists, width: w) { a, s in RibsArtistCard(artist: a, size: s) { nav.openURL(a.permalinkURL) } }
            }
        }
    }

    private func envelopes(_ items: [PlaylistItem], _ w: CGFloat, album: Bool = false) -> some View {
        RibsShelfGrid(items: items, width: w, size: album ? 176 : 240, gap: album ? 44 : 40, most: album ? 200 : 270, down: 34) { p, s in
            RibsPlaylistCard(item: p, size: s, onOpen: { nav.openPlaylist(PlaylistRef(p)) }, onPlay: { player.playPlaylist(PlaylistRef(p)) })
        }
    }
}
