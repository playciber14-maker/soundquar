import SwiftUI

/// Native Library page (stage 17e layout): a header with the avatar, greeting and the genre fingerprint
/// as one bar, then tabs instead of a long scroll: Обзор · Лайки · Плейлисты · Альбомы · Артисты.
struct LibraryPage: View {
    @ObservedObject var model: LibraryModel
    // Not observed: pages only call it. Observing it re-drew every kept page on each page switch (2026-11-27).
    let nav: NavigationModel
    @ObservedObject var theme: ThemeManager
    let player: NowPlayingBridge
    var bottomInset: CGFloat = 0

    enum Tab: String { case overview, likes, playlists, albums, artists }
    @AppStorage("libraryTab") private var tabRaw = Tab.overview.rawValue
    private var tab: Binding<Tab> {
        Binding(get: { Tab(rawValue: tabRaw) ?? .overview }, set: { tabRaw = $0.rawValue })
    }

    private var accent: Color { theme.effectiveAccent }
    private static let barColors: [UInt32] = [0xef5350, 0xf59e0b, 0xb44cf0, 0x6366f1, 0x22c55e]
    private let grid = [GridItem(.adaptive(minimum: 170, maximum: 210), spacing: 20, alignment: .top)]

    var body: some View {
        if SQDesign.look == .ribs { RibsLibrary(model: model, nav: nav, player: player, tab: tab, bottomInset: bottomInset).onAppear { model.loadIfNeeded() } } else { plain }
    }

    private var plain: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if model.state == .ready {
                    PresetTabs(tabs: [
                        (Tab.overview, "Обзор", nil),
                        (Tab.likes, "Лайки", model.likedCount > 0 ? model.likedCount : nil),
                        (Tab.playlists, "Плейлисты", model.ownPlaylists.count + model.likedPlaylists.count),
                        (Tab.albums, "Альбомы", model.likedAlbums.count),
                        (Tab.artists, "Артисты", model.artists.count),
                    ], selection: tab, accent: accent)
                    content
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 26)
            .padding(.bottom, 28 + bottomInset)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear { model.loadIfNeeded() }
    }

    /// A whole playlist, album, mix or chart.
    private func playPlaylist(_ r: PlaylistRef) { player.playPlaylist(r) }
    /// Plays `t` and then the rest of `list`.
    private func play(_ t: Track, in list: [Track]) { player.play(t, in: list) }
    private func isPlaying(_ t: Track) -> Bool {
        player.state.hasTrack && (t.permalinkURL.map { u in player.state.trackURL.map { NavigationModel.samePage(u, $0) } ?? false } ?? false)
    }

    // MARK: Header

    private var greeting: String { Self.greeting() }
    static func greeting() -> String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "Доброе утро"
        case 12..<18: return "Добрый день"
        case 18..<23: return "Добрый вечер"
        default: return "Доброй ночи"
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 24) {
                PresetAvatar(url: Artwork.sized(model.profile?.avatarURL, "t200x200"), size: 96)
                VStack(alignment: .leading, spacing: 8) {
                    let hello = model.profile.map { "\(greeting), \($0.username)" } ?? greeting
                    switch SQDesign.look {
                    case .gothic:
                        Text(hello.uppercased()).font(.custom("Menlo", size: 11)).tracking(2).foregroundStyle(Palette.textMuted)
                        Text("Library").font(.sqTitle(42)).foregroundStyle(Palette.textPrimary)
                    case .cute:
                        Text(hello.lowercased() + " ^_^").font(.sqLabel(13)).foregroundStyle(Palette.accent2)
                        Text("библиотека").font(.sqTitle(40)).foregroundStyle(Palette.textPrimary)
                    case .y2k, .glitch:
                        PresetKicker("Библиотека")
                        PageTitle(text: hello, size: 34)
                    case .ribs:
                        PageTitle(text: hello, size: 34)
                    case .classic:
                        Text("БИБЛИОТЕКА").font(.sq(12, .semibold)).tracking(2).foregroundStyle(Palette.textSecondary)
                        Text(hello).font(.sqDisplay(38, .bold)).foregroundStyle(Palette.textPrimary).lineLimit(1)
                    }
                    statusPill
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 10) {
                    if model.state == .ready, model.randomLikedTrack() != nil {
                        ActionButton(title: "Играть твой звук", symbol: "shuffle", accent: accent) {
                            if let t = model.randomLikedTrack() { play(t, in: model.likedPool) }
                        }
                    }
                    HStack(spacing: 6) {
                        IconButton(symbol: "arrow.clockwise", accent: accent) { model.refresh() }.help("Обновить")
                        IconButton(symbol: "arrow.up.right", accent: accent) { nav.open(path: "/you/library") }.help("Открыть на сайте")
                    }
                }
            }
            fingerprintBar
        }
        .padding(28)
        .presetPanel(radius: 32, opacity: SQDesign.look == .classic ? 0.5 : 0.9)
    }

    @ViewBuilder private var statusPill: some View {
        switch model.state {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Загружаю вашу музыку…").font(.sq(12.5, .medium))
            }
            .foregroundStyle(Palette.textSecondary)
        case .ready:
            SyncPill(refreshing: model.refreshing, shownFrom: model.shownFrom, error: model.refreshError)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Text(message).font(.sq(13)).foregroundStyle(Color(hex: 0xd0453f))
                    .fixedSize(horizontal: false, vertical: true)
                ActionButton(title: "Открыть soundcloud.com", symbol: "arrow.up.right", filled: false, accent: accent) { nav.open(path: "/") }
            }
        }
    }

    // MARK: Fingerprint (one bar)

    @ViewBuilder private var fingerprintBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(SQDesign.look == .gothic ? "+ SOUND FINGERPRINT · ТВОЙ ЗВУКОВОЙ ОТПЕЧАТОК"
                 : (SQDesign.look == .cute ? "твой звуковой отпечаток" : SQDesign.look == .ribs ? "Твой звуковой отпечаток" : "ТВОЙ ЗВУКОВОЙ ОТПЕЧАТОК"))
                .font(SQDesign.look == .gothic ? .custom("Menlo", size: 11).weight(.bold) : .sqLabel(SQDesign.look == .ribs ? 16 : 12, .semibold))
                .tracking(SQDesign.look == .cute || SQDesign.look == .ribs ? 0 : 2)
                .foregroundStyle(Palette.textSecondary)
            if let fp = model.fingerprint, !fp.shares.isEmpty {
                let colors = fp.shares.enumerated().map { i, s in
                    s.isOther ? Palette.textMuted.opacity(0.5) : Palette.bar(i, Self.barColors)
                }
                GeometryReader { g in
                    HStack(spacing: SQDesign.look == .classic ? 3 : 2) {
                        ForEach(Array(fp.shares.enumerated()), id: \.element.id) { i, s in
                            segment(colors[i]).frame(width: max(6, (g.size.width - CGFloat(fp.shares.count) * 3) * CGFloat(s.percent) / 100))
                        }
                    }
                }
                .frame(height: 26)
                HStack(spacing: 22) {
                    ForEach(Array(fp.shares.enumerated()), id: \.element.id) { i, s in
                        HStack(spacing: 7) {
                            segment(colors[i]).frame(width: 12, height: 12)
                            Text(s.name).font(.sq(13, .medium)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                            Text("\(s.percent)%").font(.sqMono(12)).foregroundStyle(Palette.textPrimary)
                        }
                    }
                }
                Text("По \(fp.totalTracks - fp.unspecified) трекам с жанром (лайки и история). Ещё \(fp.unspecified) без жанра не считаются.")
                    .font(.sq(12)).foregroundStyle(Palette.textMuted)
            } else {
                Text(model.state == .ready ? "Пока не из чего считать: нет лайков и прослушиваний с жанром." : "Считаю…")
                    .font(.sq(13)).foregroundStyle(Palette.textMuted)
            }
        }
    }

    @ViewBuilder private func segment(_ c: Color) -> some View {
        switch SQDesign.look {
        case .gothic: Rectangle().fill(c).overlay(Rectangle().stroke(Color.black, lineWidth: 1))
        case .cute: Rectangle().fill(c).overlay(Rectangle().stroke(Palette.ornament, lineWidth: 2))
        case .y2k: Capsule().fill(c).overlay(Capsule().stroke(Palette.ornament, lineWidth: 1.5))
                .overlay(GlossShine().clipShape(Capsule()))
        case .glitch: Rectangle().fill(c).overlay(Rectangle().stroke(Color.black, lineWidth: 1))
        case .ribs: Rectangle().fill(c)
        case .classic: RoundedRectangle(cornerRadius: 6, style: .continuous).fill(c)
        }
    }

    // MARK: Tabs

    @ViewBuilder private var content: some View {
        switch tab.wrappedValue {
        case .overview: overview
        case .likes:
            VStack(alignment: .leading, spacing: 16) {
                if model.likedCount > model.liked.count {
                    Text("Показаны последние \(model.liked.count) из \(model.likedCount).").font(.sq(12.5)).foregroundStyle(Palette.textMuted)
                }
                trackGrid(model.liked)
            }
        case .playlists:
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .center) {
                    PresetSectionTitle(title: "Ваши плейлисты", count: model.ownPlaylists.count)
                    Spacer()
                    if let book = player.trackActions.playlists {
                        ActionButton(title: "Новый плейлист", symbol: "plus", filled: false, accent: accent) { book.openDraft() }
                    }
                }
                if model.ownPlaylists.isEmpty { empty("Своих плейлистов пока нет.") } else { playlistGrid(model.ownPlaylists) }
                if !model.likedPlaylists.isEmpty {
                    PresetSectionTitle(title: "Любимые плейлисты", count: model.likedPlaylists.count)
                    playlistGrid(model.likedPlaylists)
                }
            }
        case .albums:
            if model.likedAlbums.isEmpty { empty("Любимых альбомов пока нет.") } else { playlistGrid(model.likedAlbums) }
        case .artists:
            if model.artists.isEmpty { empty("Подписок пока нет.") } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 180), spacing: 20, alignment: .top)], spacing: 24) {
                    ForEach(model.artists) { a in ArtistCard(artist: a) { nav.openURL(a.permalinkURL) } }
                }
            }
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).font(.sq(14)).foregroundStyle(Palette.textMuted).padding(.vertical, 20)
    }

    private func trackGrid(_ tracks: [Track]) -> some View {
        LazyVGrid(columns: grid, spacing: 24) {
            ForEach(tracks) { t in TrackCard(track: t, accent: accent, size: 170) { play(t, in: tracks) } }
        }
    }

    private func playlistGrid(_ items: [PlaylistItem]) -> some View {
        LazyVGrid(columns: grid, spacing: 24) {
            ForEach(items) { p in PlaylistCard(item: p, accent: accent, size: 170, onOpen: { nav.openPlaylist(PlaylistRef(p)) },
                                                  onPlay: { playPlaylist(PlaylistRef(p)) }) }
        }
    }

    // MARK: Overview

    private var overview: some View {
        VStack(alignment: .leading, spacing: 30) {
            freshBlock
            if !model.recent.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    PresetSectionTitle(title: "Недавнее")
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 18) {
                            ForEach(model.recent) { t in TrackCard(track: t, accent: accent, size: 170) { play(t, in: model.recent) } }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            monthCard
        }
    }

    @ViewBuilder private var freshBlock: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 14) {
            PresetSectionTitle(title: "Свежее от подписок", subtitle: "Собственные треки тех, на кого вы подписаны, за 2 месяца (без репостов).",
                               count: model.fresh.isEmpty ? nil : model.fresh.count)
            if model.freshLoading && model.fresh.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Смотрю новые треки у \(min(model.artists.count, FreshFeed.maxArtists)) артистов…").font(.sq(13)).foregroundStyle(Palette.textSecondary)
                }
            } else if model.fresh.isEmpty {
                empty("У ваших подписок за 2 месяца новых треков нет.")
            } else {
                HStack(alignment: .top, spacing: 24) {
                    if let first = model.fresh.first {
                        VStack(alignment: .leading, spacing: 10) {
                            HeroCover(url: Artwork.sized(first.artworkURL ?? first.artistAvatarURL, "t500x500"), accent: accent)
                                .frame(width: 240, height: 240)
                                .onTapGesture { play(first, in: model.fresh) }
                            Text(first.title).font(.sqDisplay(18, .bold)).foregroundStyle(Palette.textPrimary).lineLimit(2)
                                .frame(width: 240, alignment: .leading)
                            Text("\(first.artist) · \(FreshFeed.age(first.releaseDate(now: now), now: now))")
                                .font(.sq(13)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                        }
                    }
                    VStack(spacing: 2) {
                        ForEach(Array(model.fresh.dropFirst().prefix(7))) { t in
                            TrackRow(track: t, trailing: FreshFeed.age(t.releaseDate(now: now), now: now), playing: isPlaying(t)) { play(t, in: model.fresh) }
                        }
                    }
                    .padding(10)
                    .presetPanel(radius: 22, opacity: SQDesign.look == .classic ? 0.4 : 0.85)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var monthCard: some View {
        let m = model.month
        let isMonth = m.spanDays >= 25
        let bars = max(7, min(30, m.spanDays))
        let days = Array(m.perDay.suffix(bars))
        let maxDay = CGFloat(max(1, days.max() ?? 1))
        let period = isMonth ? "" : " за \(m.spanDays) дн."
        return HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text(isMonth ? "Твой месяц в музыке" : "Недавно в музыке")
                    .font(SQDesign.look == .cute ? .sqTitle(20) : .sqDisplay(20, .bold)).foregroundStyle(Palette.textPrimary)
                Text(m.plays == 0
                     ? "В истории нет прослушиваний за последние 30 дней."
                     : "\(m.plays) прослушиваний\(period) · около \(m.minutes) мин" + (m.topArtist.map { " · чаще всего: \($0)" } ?? ""))
                    .font(.sq(14)).foregroundStyle(Palette.textSecondary).lineLimit(2)
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<days.count, id: \.self) { i in
                    Rectangle().fill(days[i] > 0 ? accent : Palette.ink.opacity(0.10))
                        .frame(width: 6, height: max(4, 44 * CGFloat(days[i]) / maxDay))
                        .clipShape(RoundedRectangle(cornerRadius: SQDesign.look == .classic ? 3 : 0))
                }
            }
            .frame(height: 46, alignment: .bottom)
        }
        .padding(22)
        .presetPanel(radius: 26, opacity: SQDesign.look == .classic ? 0.4 : 0.85)
    }
}
