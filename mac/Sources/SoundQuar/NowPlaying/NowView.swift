import SwiftUI

/// The place of the big screen in the window: over the pages and the player bar, under the player card.
struct NowOverlay: View {
    @ObservedObject var now: NowScreen
    let player: NowPlayingBridge
    let accent: Color

    var body: some View {
        if now.phase != .closed, SQDesign.plain { NowView(now: now, player: player, presence: player.presence, appAccent: accent) }
    }
}

/// The tape is AppKit's.
private struct TapeHost: NSViewRepresentable {
    let now: NowScreen
    func makeNSView(context: Context) -> TapeView { let v = TapeView(now); now.mounted(v); return v }
    func updateNSView(_ v: TapeView, context: Context) {}
}

struct NowView: View {
    @ObservedObject var now: NowScreen
    @ObservedObject var player: NowPlayingBridge
    @ObservedObject var presence: PlayerPresence
    let appAccent: Color
    @State private var shown = AppMode.stillBackdrop

    private var accent: Color { Color(nsColor: now.accent.ns) }
    private var seen: Bool { shown && now.phase != .closing }

    var body: some View {
        GeometryReader { geo in
            let l = TapeLayout(geo.size)
            ZStack(alignment: .topLeading) {
                TapeHost(now: now)
                Group {
                    // the window's own buttons stay visible on any cover
                    RadialGradient(stops: [.init(color: .black.opacity(0.32), location: 0), .init(color: .black.opacity(0.22), location: 0.4), .init(color: .black.opacity(0), location: 1)],
                                   center: .topLeading, startRadius: 0, endRadius: 150)
                        .frame(width: 150, height: 150).opacity(now.pictured ? 1 : 0).allowsHitTesting(false)
                    foot(l)
                    side(l)
                    NowButton(symbol: "chevron.down", size: 17, help: "Свернуть (Esc)") { now.close() }
                        .offset(x: geo.size.width - 56, y: 14)
                    if let notice = presence.notice { self.notice(notice, geo.size) }
                }
                .opacity(seen ? 1 : 0)
                .animation(seen ? .easeOut(duration: 0.3) : .easeOut(duration: 0.13), value: seen)
            }
        }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityLabel("Сейчас играет")
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + (AppMode.stillBackdrop ? 0 : 0.14)) { shown = true } }
    }

    // MARK: Under the cover

    private func foot(_ l: TapeLayout) -> some View {
        let s = player.state, big = !l.narrow
        return VStack(alignment: .leading, spacing: 0) {
            NowTimes(time: now.time, duration: now.song?.duration ?? s.duration) { now.seek(fraction: $0) }
                .padding(.top, 9)
            HStack(spacing: 12) {
                FlowSwap(player.flow, key: s.trackURL?.absoluteString ?? s.title) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title.isEmpty ? "Без названия" : s.title).font(.system(size: big ? 27 : 22, weight: .bold)).tracking(-0.4).foregroundStyle(Palette.textPrimary).lineLimit(1)
                        Text(s.artist).font(.system(size: big ? 16 : 14.5)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity).frame(height: big ? 54 : 47)
                .opacity(s.skipping ? 0.4 : 1).animation(.easeOut(duration: 0.12), value: s.skipping)
                .help(s.title)
                if s.canLike { LikeButton(liked: s.liked, accent: accent, size: 19) { player.toggleLike() } }
            }
            .padding(.top, big ? 6 : 4)
            HStack(spacing: 0) {
                HStack(spacing: big ? 6 : 0) {
                    NowButton(symbol: "shuffle", size: 15, on: s.shuffle, accent: accent, help: s.shuffle ? "Перемешивание включено: выключить" : "Играть вперемешку") { player.setShuffle(!player.shuffleWanted) }
                        .disabled(!s.canShuffle)
                    NowButton(symbol: "backward.fill", size: 17, help: "Предыдущий трек") { player.send(.previous) }
                    play(s.playing)
                    NowButton(symbol: "forward.fill", size: 17, help: "Следующий трек") { player.send(.next) }
                    NowButton(symbol: s.repeatMode == .one ? "repeat.1" : "repeat", size: 15, on: s.repeatMode != .off, accent: accent, help: RepeatToggle.help(s.repeatMode)) { player.cycleRepeat() }
                        .disabled(!s.canShuffle)
                        .accessibilityLabel("Повтор").accessibilityValue(RepeatToggle.label(s.repeatMode))
                }
                Spacer(minLength: 4)
                HStack(spacing: big ? 2 : 0) {
                    NowButton(symbol: "quote.bubble", size: 16, on: now.tab == .words && now.hasWords && now.lyrics.state != .off, accent: accent, help: wordsHelp) { now.openWords() }
                        .disabled(!now.hasWords)
                    NowButton(symbol: "list.bullet", size: 16, on: now.tab == .queue, accent: accent, help: now.tab == .queue ? "Закрыть очередь" : "Очередь") {
                        now.tab = now.tab == .queue ? .words : .queue
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    NowButton(symbol: VolumeMath.symbol(volume: player.volume, muted: player.muted), size: 14, help: player.muted ? "Включить звук" : "Выключить звук") { player.toggleMute() }
                    if big {
                        VolumeSlider(value: player.muted ? 0 : player.volume, maximum: VolumeMath.maximum, accent: accent) { v, done in player.setVolume(v, commit: done) }
                            .frame(width: 88).help("Громкость SoundQuar")
                    }
                }
            }
            .padding(.top, big ? 14 : 8).padding(.leading, -8)
        }
        .padding(.horizontal, 24)
        .frame(width: l.cover, alignment: .leading)
        .offset(y: l.cover + 5)
    }

    private var wordsHelp: String {
        switch now.lyrics.state {
        case .undecided, .ready: return "Текст песни"
        case .off: return "Поиск текстов выключен. Нажмите, чтобы включить"
        case .looking: return "Ищу текст…"
        case .none: return now.song?.track.isPiece == true ? "Это отрывок трека: текст к нему не подставить" : "У этого трека текста нет"
        }
    }

    private func play(_ playing: Bool) -> some View {
        Button { player.send(.toggle) } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(Color(nsColor: now.on.ns))
                .offset(x: playing ? 0 : 1.5)
                .frame(width: 54, height: 54).background(Circle().fill(accent)).contentShape(Circle())
        }
        .buttonStyle(NowPress())
        .help(playing ? "Пауза" : "Играть").accessibilityLabel(playing ? "Пауза" : "Играть")
        .padding(.horizontal, 6)
    }

    // MARK: To the right of the sound

    @ViewBuilder private func side(_ l: TapeLayout) -> some View {
        let side = now.side
        ZStack(alignment: .topLeading) {
            switch side {
            case .queue:
                NowQueue(queue: player.queue, player: player, accent: appAccent)
                    .padding(.top, 26).padding(.trailing, l.narrow ? 54 : 70).transition(.opacity)
            case .question:
                NowQuestion(accent: accent, on: Color(nsColor: now.on.ns)) { yes in now.lyrics.decide(yes) }
                    .frame(maxWidth: 380, alignment: .leading).padding(.trailing, 24)
                    .offset(y: l.needle - 74).transition(.opacity)
            case .loose(let lines):
                NowLoose(lines: lines, size: l.font * 0.78, top: l.needle * 0.42)
                    .frame(width: l.textWidth, alignment: .leading).transition(.opacity)
            case .words, .sound: EmptyView()
            }
        }
        .frame(width: max(0, l.size.width - l.textX), height: l.size.height, alignment: .topLeading)
        .overlay(alignment: .bottomTrailing) {                  // where the longest sound does not reach
            if case .ready = now.lyrics.state, now.tab == .words {
                Text("Текст: LRCLIB").font(.system(size: 11.5)).foregroundStyle(Palette.textMuted).padding(.bottom, 14).padding(.trailing, l.narrow ? 14 : 24).allowsHitTesting(false).transition(.opacity)
            }
        }
        .offset(x: l.textX)
        .animation(.easeOut(duration: AppMode.stillBackdrop ? 0 : 0.22), value: side)
    }

    private func notice(_ text: String, _ size: CGSize) -> some View {
        Text(text)
            .font(.sq(13, .medium)).foregroundStyle(Palette.textPrimary).lineLimit(3).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 18).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.ink.opacity(0.16), lineWidth: 1))
            .frame(maxWidth: 620).padding(.bottom, 24)
            .frame(width: size.width, height: size.height, alignment: .bottom)
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

/// The equalizer's panel over the big screen (⇧⌘E), in its right lower corner.
struct EqualizerOverNow: View {
    @ObservedObject var under: NowUnder
    @ObservedObject var presence: PlayerPresence
    let player: NowPlayingBridge
    let accent: Color
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear.allowsHitTesting(false)
            if under.covered, presence.equalizerOpen {
                EqualizerPanel(eq: player.equalizer, accent: accent) { player.closeEqualizer() }
                    .padding(.top, 60).padding(.trailing, 24).padding(.bottom, 24)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.88), value: presence.equalizerOpen)
    }
}

/// The times at both ends of the line under the cover; for VoiceOver also the slider itself.
private struct NowTimes: View {
    @ObservedObject var time: NowTime
    let duration: Double
    let seek: (Double) -> Void
    var body: some View {
        HStack {
            Text(Clock.format(Double(time.second)))
            Spacer()
            Text(Clock.format(duration))
        }
        .font(.system(size: 13)).monospacedDigit().foregroundStyle(Palette.textMuted)
        .frame(height: 16)
        .accessibilityElement(children: .ignore).accessibilityLabel("Перемотка")
        .accessibilityValue("\(Clock.format(Double(time.second))) из \(Clock.format(duration))")
        .accessibilityAdjustableAction { d in
            guard duration > 0 else { return }
            seek(min(1, max(0, (Double(time.second) + (d == .increment ? 5 : -5)) / duration)))
        }
    }
}

struct NowPress: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.92 : 1).animation(.easeOut(duration: 0.12), value: c.isPressed) }
}

/// A button of the big screen; `on`: in the colour of the cover.
struct NowButton: View {
    let symbol: String, size: CGFloat
    var on = false
    var accent = Color.primary
    let help: String
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .foregroundStyle(on ? accent : hover && enabled ? Palette.textPrimary : Palette.textSecondary)
                .frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(NowPress())
        .opacity(enabled ? 1 : 0.3)
        .onHover { hover = $0 }
        .help(help).accessibilityLabel(help)
    }
}

/// Asked once, on the screen itself; nothing is sent before "Искать".
private struct NowQuestion: View {
    let accent: Color, on: Color
    let answer: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Искать тексты песен?").font(.system(size: 22, weight: .bold)).foregroundStyle(Palette.textPrimary)
            Text("Название, исполнитель и длина трека уйдут на lrclib.net, открытую базу текстов. Ответ можно поменять в настройках.")
                .font(.system(size: 14.5)).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { answer(true) } label: { label("Искать", on).background(Capsule().fill(accent)).contentShape(Capsule()) }
                Button { answer(false) } label: { label("Не надо", Palette.textPrimary).background(Capsule().stroke(Palette.divider, lineWidth: 1.5)).contentShape(Capsule()) }
            }
            .buttonStyle(NowPress()).padding(.top, 6)
        }
    }
    private func label(_ t: String, _ c: Color) -> some View { Text(t).font(.system(size: 14, weight: .semibold)).foregroundStyle(c).padding(.horizontal, 18).frame(height: 36) }
}

/// Words nobody has put seconds to: they stand still and are read like a page.
private struct NowLoose: View {
    let lines: [String], size: CGFloat, top: CGFloat
    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: size * 0.38) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    if l.isEmpty { Color.clear.frame(height: size * 0.6) } else {
                        Text(l).font(.system(size: size, weight: .medium)).foregroundStyle(Palette.textPrimary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, top).padding(.bottom, 130)
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.86), .init(color: .clear, location: 0.98)], startPoint: .top, endPoint: .bottom))
    }
}

/// What comes next, in the place of the words. The rows are those of the queue screen.
private struct NowQueue: View {
    @ObservedObject var queue: QueueModel
    let player: NowPlayingBridge
    let accent: Color
    var continueAfterList = Prefs.continueAfterList

    var body: some View {
        let up = queue.upcoming, related = up.firstIndex { $0.source == .related }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(up.isEmpty ? "Дальше ничего нет" : "Дальше").font(.system(size: 17, weight: .semibold)).foregroundStyle(Palette.textPrimary)
                Spacer()
                if !up.isEmpty { QueueTextButton(title: "Очистить следующее") { player.clearUpcoming() } }
            }
            .frame(height: 30).padding(.leading, 16)
            List {
                ForEach(Array(up.enumerated()), id: \.element.id) { i, e in
                    QueueRow(entry: e, isCurrent: false, accent: accent, relatedStart: i == related, book: player.trackActions.playlists,
                             onPlay: { player.playQueued(entry: e.id) }, onRemove: { player.removeQueued(entry: e.id) })
                        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0)).listRowSeparator(.hidden).listRowBackground(Color.clear)
                }
                .onMove { from, to in player.moveQueued(from: from, to: to) }
                Text(QueueTail.of(repeat: queue.repeatMode, continueAfterList: continueAfterList).text)
                    .font(.sq(12)).foregroundStyle(Palette.textMuted).padding(.vertical, 10).padding(.leading, 8).moveDisabled(true)
                    .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .listStyle(.plain).scrollContentBackground(.hidden).scrollIndicators(.never)
            .environment(\.defaultMinListRowHeight, 10)
        }
    }
}

/// The cover in the player bar. In the plain themes it is a button that opens the big screen; it steps out while its cover is there.
struct BarCover: View {
    let url: URL?
    let radius: CGFloat
    let flow: TrackFlow
    let now: NowScreen
    @ObservedObject var under: NowUnder
    @State private var hover = false

    var body: some View {
        let cover = ArtworkView(url: url, radius: radius, flow: flow).frame(width: 52, height: 52)
        if SQDesign.plain {
            Button { now.open() } label: {
                cover
                    .overlay {
                        ZStack {
                            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.black.opacity(0.45))
                            Image(systemName: "chevron.up").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                        }
                        .opacity(hover ? 1 : 0).animation(.easeOut(duration: 0.12), value: hover).allowsHitTesting(false)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(NowPress())
            .onHover { hover = $0 }
            .opacity(under.coverAway ? 0 : 1)
            .background(GeometryReader { g in
                Color.clear.onAppear { now.barCover = g.frame(in: .global) }.onChange(of: g.frame(in: .global)) { _, f in now.barCover = f }
            })
            .help("Открыть большой экран (⇧⌘N)").accessibilityLabel("Открыть большой экран")
        } else { cover }
    }
}
