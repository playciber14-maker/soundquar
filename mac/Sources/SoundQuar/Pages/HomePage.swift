import SwiftUI

/// Native Home page (stage 17d layout, the same for every preset; each preset draws it its own way):
///  1. the flow: a big cover and the track's real waveform from the personal SoundCloud mix,
///  2. "Продолжить": the six last played tracks,
///  3. "Волна" (the mix) beside "От любимых" (a fresh track of each favourite artist),
///  4. "Свежее" (from follows) beside "Глубже" (little-known tracks of the user's genres).
/// All data comes from SoundCloud (see HomeModel).
struct HomePage: View {
    @ObservedObject var model: HomeModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var catalog: CatalogModel
    // Not observed: pages only call it. Observing it re-drew every kept page on each page switch (2026-11-27).
    let nav: NavigationModel
    @ObservedObject var theme: ThemeManager
    @ObservedObject var player: NowPlayingBridge
    var bottomInset: CGFloat = 0

    @State private var flowTrack: Track?
    @State private var wave: [Double] = []

    private var accent: Color { theme.effectiveAccent }

    var body: some View {
        ScrollView {
            if lightTable { ribsTable }
            VStack(alignment: .leading, spacing: 40) {
                if !lightTable { greeting; hero }
                if !continueTracks.isEmpty { continueBlock }
                HStack(alignment: .top, spacing: 28) {
                    waveBlock.frame(maxWidth: .infinity, alignment: .topLeading)
                    favoritesBlock.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                HStack(alignment: .top, spacing: 28) {
                    freshBlock.frame(maxWidth: .infinity, alignment: .topLeading)
                    deeperBlock.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                footer
            }
            .padding(.horizontal, 36)
            .padding(.top, lightTable ? 14 : 26)
            .padding(.bottom, 28 + bottomInset)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            model.showSaved()
            library.loadIfNeeded()
            catalog.loadIfNeeded()
            catalog.setFingerprint(library.fingerprint)
            rebuild()
            refreshFlowTrack()
        }
        .onChange(of: catalog.sections) { _, _ in rebuild() }
        .onChange(of: catalog.charts) { _, _ in rebuild() }
        .onChange(of: library.fingerprint) { _, fp in catalog.setFingerprint(fp); rebuild() }
        .onChange(of: library.topArtists) { _, _ in rebuild() }
        .onChange(of: player.state.trackURL) { _, _ in refreshFlowTrack() }
        .onChange(of: model.mixTracks) { _, _ in refreshFlowTrack() }
    }

    private func rebuild(force: Bool = false) {
        guard catalog.state == .ready else { return }
        model.update(sections: catalog.sections, charts: catalog.charts, fingerprint: library.fingerprint,
                     topArtists: library.topArtists, force: force)
    }

    /// Plays `t` and then the rest of `list`.
    private func play(_ t: Track, in list: [Track]) { player.play(t, in: list) }

    private func samePath(_ a: URL?, _ b: URL?) -> Bool {
        guard let a, let b else { return false }
        return NavigationModel.samePage(a, b)
    }

    private func isPlaying(_ t: Track) -> Bool { player.state.hasTrack && samePath(t.permalinkURL, player.state.trackURL) }

    // MARK: The light table of "На рёбрах" (instead of the greeting and the flow card)

    private var lightTable: Bool { SQDesign.look == .ribs && !XRayEngine.unavailable }

    private var ribsTable: some View {
        RibsTable(player: player, queue: player.queue, track: flowTrack, live: flowIsPlaying, bars: wave,
                  mix: model.mix, mixTracks: model.mixTracks, loading: catalog.state != .ready,
                  flow: {
                      if let first = model.mixTracks.first { play(first, in: model.mixTracks) }
                      else if let mix = model.mix { player.playPlaylist(PlaylistRef(mix)) } else if let t = flowTrack { play(t, in: [t]) }
                  },
                  openMix: { if let mix = model.mix { nav.openPlaylist(PlaylistRef(mix)) } },
                  refresh: { catalog.refresh(); library.refresh(); rebuild(force: true) })
    }

    // MARK: Greeting

    private var greetingWord: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: return "утро"
        case 12..<18: return "день"
        case 18..<23: return "вечер"
        default: return "ночи"
        }
    }

    private var greeting: some View {
        let name = library.profile?.username ?? ""
        let first = greetingWord == "ночи" ? "Доброй" : (greetingWord == "утро" ? "Доброе" : "Добрый")
        return HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                switch SQDesign.look {
                case .gothic:
                    Text("THE CURRENT · ЛИЧНАЯ РЕКА · 24/7").font(.custom("Menlo", size: 11)).tracking(2).foregroundStyle(Palette.textMuted)
                    let en = ["ночи": "Good night", "утро": "Good morning", "день": "Good afternoon"][greetingWord] ?? "Good evening"
                    (Text("\(en), ").font(.sqTitle(40)).foregroundStyle(Palette.textPrimary)
                     + Text(name).font(.sqDisplay(36, .bold)).foregroundStyle(Palette.textSecondary))
                        .lineLimit(1)
                case .cute:
                    Text("личная речка · течёт 24/7 ~").font(.sqLabel(13)).foregroundStyle(Palette.accent2)
                    Text("\(first.lowercased()) \(greetingWord), \(name) >_<").font(.sqTitle(36)).foregroundStyle(Palette.textPrimary).lineLimit(1)
                case .ribs:
                    PageTitle(text: "\(first) \(greetingWord), \(name)", size: 34)
                case .y2k, .glitch:
                    PresetKicker("Личная река · течёт 24/7")
                    PageTitle(text: "\(first) \(greetingWord), \(name)", size: 36)
                case .classic:
                    Text("ЛИЧНАЯ РЕКА · ТЕЧЁТ 24/7").font(.sq(12, .semibold)).tracking(2.6).foregroundStyle(Palette.textMuted)
                    (Text("\(first) ").foregroundStyle(Palette.textPrimary)
                     + Text("\(greetingWord), \(name)")
                        .foregroundStyle(LinearGradient(colors: SQDesign.plain ? [Palette.textSecondary] : [Color(hex: 0xc084fc), Color(hex: 0xf5d0fe)], startPoint: .leading, endPoint: .trailing)))
                        .font(.sqDisplay(40, .bold)).lineLimit(1)
                }
            }
            Spacer()
            ArtworkView(url: Artwork.sized(library.profile?.avatarURL, "t200x200"), radius: SQDesign.look == .classic || SQDesign.look == .y2k ? 40 : (SQDesign.look == .gothic ? 1 : (SQDesign.look == .glitch ? 4 : 0)))
                .frame(width: 64, height: 64)
                .overlay {
                    switch SQDesign.look {
                    case .gothic: Rectangle().stroke(Color(white: 0.4), lineWidth: 1).padding(-4)
                    case .cute: PixelRect(step: 3).stroke(Palette.ornament, lineWidth: 2)
                    case .y2k: Circle().stroke(Palette.ornament, lineWidth: 3)
                    case .glitch: RoundedRectangle(cornerRadius: 4).stroke(Palette.defaultAccent, lineWidth: 1.5).shadow(color: Palette.accent2, radius: 8)
                    case .ribs, .classic: EmptyView()
                    }
                }
        }
    }

    // MARK: Flow (hero)

    /// The track the flow card shows: the one playing now, else the first track of the mix.
    private func refreshFlowTrack() {
        let current = player.state.trackURL
        if let current, player.state.hasTrack {
            // the player knows its track already, so the big card changes along with it
            let own = player.queue.current.map(\.track).flatMap { $0.waveformURL != nil && samePath($0.permalinkURL, current) ? $0 : nil }
            if let known = own ?? (model.mixTracks + library.fresh + library.liked + library.recent).first(where: { samePath($0.permalinkURL, current) }) {
                setFlow(known)
            } else {
                Task {
                    if let t = try? await library.resolve(current), player.state.trackURL == current { setFlow(t) }
                }
            }
        } else if let first = model.mixTracks.first {
            setFlow(first)
        }
    }

    private func setFlow(_ t: Track) {
        guard flowTrack?.id != t.id || wave.isEmpty else { return }
        flowTrack = t
        Task {
            let w = await Waveform.load(t.waveformURL)
            if flowTrack?.id == t.id { wave = w }
        }
    }

    private var flowIsPlaying: Bool { samePath(flowTrack?.permalinkURL, player.state.trackURL) }

    private var hero: some View {
        let t = flowTrack
        let live = flowIsPlaying
        let staticDuration = (t?.durationMs ?? 0) / 1000
        return HStack(alignment: .top, spacing: 30) {
            HeroCover(url: Artwork.sized(t?.artworkURL ?? t?.artistAvatarURL, "t500x500"), accent: accent, flow: player.flow)
                .frame(width: 250, height: 250)
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text(SQDesign.look == .gothic ? "NOW · ТЕЧЕНИЕ" : (SQDesign.look == .cute ? "сейчас течёт" : "ТЕЧЕНИЕ"))
                        .font(SQDesign.look == .gothic ? .custom("Menlo", size: 12).weight(.bold) : .sqLabel(12, .bold))
                        .tracking(SQDesign.look == .cute ? 0 : 2.4)
                        .foregroundStyle(accent)
                    if let mix = model.mix {
                        Button { nav.openPlaylist(PlaylistRef(mix)) } label: {
                            Text("· \(mix.title) ▸").font(.sq(13)).foregroundStyle(Palette.textMuted).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help("Все треки микса")
                    }
                }
                if let t {
                    FlowSwap(player.flow, key: "\(t.id)") {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(t.title).font(.sqDisplay(30, .bold)).foregroundStyle(Palette.textPrimary).lineLimit(2)
                            Text(SQDesign.look == .gothic ? t.artist.uppercased() : t.artist)
                                .font(SQDesign.look == .gothic ? .custom("Menlo", size: 14) : .sq(17))
                                .foregroundStyle(Palette.textSecondary).lineLimit(1)
                        }
                    }
                    ClockWaveform(clock: player.clock, flow: player.flow, live: live, bars: wave, accent: accent) { player.seek(to: $0) }
                    .frame(height: 70)
                    .padding(.top, 6)
                } else {
                    Text(catalog.state == .ready ? "Персональный микс SoundCloud не найден в ваших подборках." : "Собираю ваш поток…")
                        .font(.sq(14)).foregroundStyle(Palette.textMuted).frame(height: 120)
                }
                HStack(spacing: 14) {
                    ActionButton(title: "Плыть по течению", symbol: "play.fill", accent: accent) {
                        if let first = model.mixTracks.first { play(first, in: model.mixTracks) }
                        else if let mix = model.mix { player.playPlaylist(PlaylistRef(mix)) } else if let t { play(t, in: [t]) }
                    }
                    .disabled(model.mix == nil && t == nil)
                    ClockLabel(clock: player.clock, live: live, staticDuration: staticDuration)
                        .frame(width: 130, height: 18)
                    Spacer()
                    IconButton(symbol: "arrow.clockwise", accent: accent) { catalog.refresh(); library.refresh(); rebuild(force: true) }
                        .help("Обновить")
                }
            }
        }
        .padding(26)
        .presetPanel(radius: 32, opacity: SQDesign.look == .classic ? 0.55 : 0.9)
    }

    // MARK: Continue

    private var continueTracks: [Track] {
        var seen = Set<Int>()
        return Array(library.recent.filter { seen.insert($0.id).inserted }.prefix(6))
    }

    private var continueBlock: some View {
        VStack(alignment: .leading, spacing: 16) {
            PresetSectionTitle(title: "Продолжить")
            GeometryReader { g in
                let size = max(120, (g.size.width - 5 * 18) / 6)
                HStack(alignment: .top, spacing: 18) {
                    ForEach(continueTracks) { t in
                        TrackCard(track: t, accent: accent, size: size) { play(t, in: continueTracks) }
                    }
                }
            }
            .frame(height: 230)
        }
    }

    // MARK: Wave + favourites

    private var waveTracks: [Track] {
        Array(model.mixTracks.filter { $0.id != flowTrack?.id }.prefix(10))
    }

    private var waveBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            PresetSectionTitle(title: "Волна", subtitle: "Следующее в твоём миксе SoundCloud.")
            VStack(spacing: 2) {
                if waveTracks.isEmpty {
                    Text("Микс ещё не загружен.").font(.sq(13)).foregroundStyle(Palette.textMuted).padding(16)
                }
                ForEach(Array(waveTracks.enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t, lead: String(format: "%02d", i + 1), trailing: Clock.format(t.durationMs / 1000),
                             playing: isPlaying(t)) { play(t, in: waveTracks) }
                }
                if let second = model.secondMix {
                    Button { nav.openPlaylist(PlaylistRef(second)) } label: {
                        Text("ещё микс: «\(second.title)» ▸").font(.sqLabel(13)).foregroundStyle(accent)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .presetPanel(radius: 24, opacity: SQDesign.look == .classic ? 0.4 : 0.85)
        }
    }

    private var favoritesBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            PresetSectionTitle(title: "От любимых", subtitle: "Свежий трек каждого артиста, которого ставишь чаще всего.")
            VStack(spacing: 2) {
                if library.topArtists.isEmpty {
                    Text(library.state == .ready ? "В истории пока мало прослушиваний." : "Смотрю историю…")
                        .font(.sq(13)).foregroundStyle(Palette.textMuted).padding(16)
                }
                ForEach(library.topArtists.prefix(8)) { a in
                    FavoriteRow(artist: a, track: model.favoriteFresh[a.id], playing: model.favoriteFresh[a.id].map(isPlaying) ?? false) {
                        if let t = model.favoriteFresh[a.id] { play(t, in: library.topArtists.prefix(8).compactMap { model.favoriteFresh[$0.id] }) }
                    }
                }
            }
            .padding(12)
            .presetPanel(radius: 24, opacity: SQDesign.look == .classic ? 0.4 : 0.85)
        }
    }

    // MARK: Fresh + deeper

    private static let shortDate: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.dateFormat = "d MMM"; return f
    }()

    private var freshBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            PresetSectionTitle(title: "Свежее", subtitle: "Новое у тех, на кого ты подписан.")
            VStack(spacing: 2) {
                if library.fresh.isEmpty {
                    Text(library.freshLoading ? "Смотрю новые треки…" : "За 2 месяца новых треков нет.")
                        .font(.sq(13)).foregroundStyle(Palette.textMuted).padding(16)
                }
                ForEach(Array(library.fresh.prefix(6))) { t in
                    TrackRow(track: t, lead: t.releaseDate().map { Self.shortDate.string(from: $0) },
                             trailing: Clock.format(t.durationMs / 1000), playing: isPlaying(t)) { play(t, in: library.fresh) }
                }
            }
            .padding(12)
            .presetPanel(radius: 24, opacity: SQDesign.look == .classic ? 0.4 : 0.85)
        }
    }

    private var deeperBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            PresetSectionTitle(title: "Глубже", subtitle: "Не на слуху, но в твоём ключе: до \(Compact.format(HomeModel.deeperMaxPlays)) прослушиваний.")
            VStack(spacing: 2) {
                if model.deeper.isEmpty {
                    Text("Ищу в чартах твоих жанров…").font(.sq(13)).foregroundStyle(Palette.textMuted).padding(16)
                }
                ForEach(Array(model.deeper.prefix(6))) { t in
                    TrackRow(track: t, trailing: "\(Compact.format(t.playbackCount)) ▶", playing: isPlaying(t)) { play(t, in: model.deeper) }
                }
            }
            .padding(12)
            .presetPanel(radius: 24, opacity: SQDesign.look == .classic ? 0.4 : 0.85)
        }
    }

    private var footer: some View {
        let text: String
        switch SQDesign.look {
        case .gothic: text = "+ · † · THE CURRENT NEVER STOPS · † · +"
        case .cute: text = "течение не кончается x_x  <3"
        case .y2k: text = "✦ · течение продолжается · ✦"
        case .glitch: text = ">> течение продолжается_ // no signal lost"
        case .ribs: text = "Течение продолжается, очередь доливается сама"
        case .classic: text = "∞  ·  течение продолжается — очередь доливается сама"
        }
        return Text(text)
            .font(SQDesign.look == .cute ? .sqLabel(15) : .sqMono(13))
            .foregroundStyle(Palette.textMuted)
            .frame(maxWidth: .infinity).frame(height: 70)
    }
}

/// A favourite artist with their newest track (Home, "От любимых").
struct FavoriteRow: View {
    let artist: FavoriteArtist
    let track: Track?
    var playing = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ArtworkView(url: Artwork.sized(artist.avatarURL, "t200x200"), radius: SQDesign.look == .classic ? 25 : (SQDesign.look == .gothic ? 1 : 0))
                    .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(artist.name).font(.sq(14.5, .semibold)).foregroundStyle(Palette.textPrimary).lineLimit(1)
                    Text(track?.title ?? "свежего трека нет").font(.sq(13)).foregroundStyle(playing ? Palette.accent2 : Palette.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("\(artist.plays)×").font(.sqMono(12)).foregroundStyle(Palette.textMuted)
                    .help("\(artist.plays) прослушиваний в истории")
            }
            .padding(.vertical, 6).padding(.horizontal, 10)
            .background(Palette.ink.opacity(hover ? 0.06 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(track == nil)
        .pageHover { hover = $0 }
    }
}

/// The big cover of the flow, framed in the preset's style.
struct HeroCover: View {
    let url: URL?
    let accent: Color
    var flow: TrackFlow?

    var body: some View {
        switch SQDesign.look {
        case .gothic:
            ArtworkView(url: url, radius: 1, flow: flow)
                .overlay(Rectangle().stroke(Color.white, lineWidth: 1))
                .padding(6)
                .overlay(Rectangle().stroke(Color(white: 0.35), lineWidth: 1))
                .overlay(AsciiCorners(color: Color(white: 0.7), inset: 4))
                .overlay(alignment: .topLeading) {
                    IronCross().fill(Color.white).frame(width: 22, height: 22).offset(x: -11, y: -11)
                }
                .pulseGlow(.white, radius: 18)
        case .cute:
            ArtworkView(url: url, radius: 0, flow: flow)
                .clipShape(PixelRect(step: 6))
                .overlay(PixelRect(step: 6).stroke(Palette.ornament, lineWidth: 3))
                .overlay(alignment: .topTrailing) { PixelSprite(sprite: .bow, pixel: 5).offset(x: 14, y: -14) }
                .overlay(alignment: .bottomLeading) { PixelSprite(sprite: .bandage, pixel: 4).offset(x: -10, y: 10) }
                .pulseGlow(accent, radius: 20)
        case .y2k:
            ArtworkView(url: url, radius: 24, flow: flow)
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Palette.ornament, lineWidth: 3))
                .overlay(alignment: .topTrailing) { Sparkle().fill(Color.white).frame(width: 30, height: 36).shadow(color: Palette.ornament, radius: 2).offset(x: 12, y: -14) }
                .overlay(alignment: .bottomLeading) { Sparkle().fill(Palette.accent2).frame(width: 20, height: 24).offset(x: -8, y: 10) }
                .pulseGlow(Color(hex: 0x8ec5ff), radius: 24)
        case .glitch:
            ArtworkView(url: url, radius: 3, flow: flow)
                .overlay(Rectangle().stroke(Palette.defaultAccent, lineWidth: 1.5))
                .overlay(alignment: .topLeading) { BiohazardMark(color: Palette.defaultAccent).frame(width: 30, height: 30).offset(x: -12, y: -12) }
                .pulseGlow(Palette.accent2, radius: 24)
        case .ribs:
            ArtworkView(url: url, radius: 5, flow: flow)
                .overlay(alignment: .top) { FilmClip().offset(y: -9) }
                .shadow(color: Palette.ornament.opacity(0.2), radius: 12, y: 6)
        case .classic:
            ArtworkView(url: url, radius: 24, flow: flow)
                .pulseGlow(accent, radius: 22)
        }
    }
}

