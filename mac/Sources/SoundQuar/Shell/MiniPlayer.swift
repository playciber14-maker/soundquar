import SwiftUI

// MARK: Sleep timer button

/// The moon in the player: a menu of times, and the time left under it while the timer runs.
struct SleepButton: View {
    @ObservedObject var sleep: SleepTimer
    /// "End of track" needs a track with a known length.
    let canEndWithTrack: Bool
    let accent: Color
    @State private var hover = false

    var body: some View {
        let on = sleep.mode != nil
        Menu {
            Section("Таймер сна") {
                ForEach(SleepMode.minuteChoices, id: \.self) { m in choice("\(m) минут", .minutes(m)) }
                choice("До конца трека", .endOfTrack).disabled(!canEndWithTrack)
            }
            if on { Button("Отменить таймер") { sleep.cancel() } }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: on ? "moon.fill" : "moon").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? (SQDesign.look == .classic ? accent : Palette.defaultAccent)
                                        : (hover ? Palette.textPrimary : Palette.textMuted))
                if let left = sleep.label {
                    Text(left).font(.sqMono(9)).monospacedDigit().foregroundStyle(Palette.textSecondary)
                        .fixedSize()
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .frame(width: 30, height: 30)
        .onHover { hover = $0 }
        .help(on ? "Таймер сна включён" : "Таймер сна")
        .accessibilityLabel("Таймер сна")
    }

    private func choice(_ title: String, _ m: SleepMode) -> some View {
        Button { sleep.start(m) } label: {
            if sleep.mode == m { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

// MARK: Shared pieces

/// The heart, in the preset's style.
struct LikeButton: View {
    let liked: Bool
    let accent: Color
    var size: CGFloat = 16
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Group {
                if SQDesign.look == .cute && liked {
                    PixelSprite(sprite: .stitchedHeart, pixel: 3)
                } else {
                    Image(systemName: liked ? "heart.fill" : "heart").font(.sq(size, .semibold))
                        .foregroundStyle(liked ? accent : Palette.textSecondary)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(liked ? "Убрать из лайков" : "Нравится")
    }
}

private func key(_ s: TrackState) -> String { s.trackURL?.absoluteString ?? s.title }

private struct TrackNames: View {
    let state: TrackState
    let size: CGFloat
    var alignment: HorizontalAlignment = .leading
    var body: some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(state.hasTrack ? state.title : "Ничего не играет").font(.sqDisplay(size, .semibold))
                .foregroundStyle(Palette.textPrimary).lineLimit(1)
            Text(SQDesign.look == .gothic ? state.artist.uppercased() : state.artist)
                .font(SQDesign.look == .gothic ? .custom("Menlo", size: size * 0.74) : .sq(size * 0.83))
                .foregroundStyle(Palette.textMuted).lineLimit(1)
        }
        .opacity(state.skipping ? 0.4 : 1)
    }
}

/// The names in "На рёбрах": the title written in red pencil, one line that gets smaller, then is cut.
private struct RibsNames: View {
    let state: TrackState
    let size: CGFloat, width: CGFloat
    var alignment: HorizontalAlignment = .leading
    var body: some View {
        let title = state.hasTrack ? state.title : "Ничего не играет"
        let hand = PencilTitle.hasLetters(title, "Marck Script"), face = hand ? "Marck Script" : "FiraSansCondensed-SemiBold", full = hand ? size : size * 0.72
        let fit = min(full, max(full * 0.6, full * (width - 3) / max(1, PencilTitle.measure(title, face, full))))
        VStack(alignment: alignment, spacing: 0) {
            Text(title).font(.custom(face, size: fit)).kerning(-0.02 * fit).foregroundStyle(Palette.defaultAccent).lineLimit(1).frame(height: size * 1.15)
            Text(state.artist).font(.sq(size * 0.42 + 1)).foregroundStyle(Palette.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: width, alignment: alignment == .center ? .center : .leading)
        .opacity(state.skipping ? 0.4 : 1)
    }
}

// MARK: Card inside the main window

/// The window going out of focus behind the card (see `WindowSnapshot`), then back. While shown it takes every click: a click
/// closes the card.
struct WindowBlur: NSViewRepresentable {
    let shown: Bool
    let picture: WindowSnapshot?
    let onClick: () -> Void
    static let duration = 0.6

    final class BlurView: NSView {
        private let soft = NSImageView(), strong = NSImageView(), dim = NSView()
        var onClick: () -> Void = {}
        private(set) var shown = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            for v in [soft, strong] { v.imageScaling = .scaleAxesIndependently }
            for v in [soft, strong, dim] {
                v.wantsLayer = true
                v.alphaValue = 0
                v.autoresizingMask = [.width, .height]
                v.frame = bounds
                addSubview(v)
            }
            isHidden = true
        }
        required init?(coder: NSCoder) { fatalError() }

        func show(_ on: Bool, _ picture: WindowSnapshot?) {
            guard on != shown else { return }
            shown = on
            if on {
                soft.image = picture?.soft; strong.image = picture?.strong
                // without a picture the page is only covered by the preset's own colour
                dim.layer?.backgroundColor = picture == nil ? NSColor(hex: SQDesign.tokens.contentBottom).withAlphaComponent(0.9).cgColor
                    : NSColor.black.withAlphaComponent(SQDesign.tokens.light ? 0.08 : 0.3).cgColor
                isHidden = false
            }
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || AppMode.preview
            let time = still ? 0 : WindowBlur.duration
            // First slightly, then fully out of focus; the same way back.
            fade(soft, to: on ? 1 : 0, after: on ? 0 : time * 0.4, for: time * 0.6)
            fade(strong, to: on ? 1 : 0, after: on ? time * 0.3 : 0, for: time * 0.7)
            fade(dim, to: on ? 1 : 0, after: 0, for: time)
            guard !on else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + time + 0.05) { [weak self] in
                guard let self, !self.shown else { return }
                self.isHidden = true                        // hidden, it costs nothing
                self.soft.image = nil; self.strong.image = nil
            }
        }

        private func fade(_ v: NSView, to alpha: CGFloat, after delay: Double, for time: Double) {
            guard time > 0, let l = v.layer else { v.alphaValue = alpha; return }
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = (l.presentation() ?? l).opacity    // closed while still opening: goes on from where it is
            a.toValue = alpha
            a.duration = time
            a.beginTime = CACurrentMediaTime() + delay
            a.fillMode = .backwards
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            v.alphaValue = alpha
            l.add(a, forKey: "fade")
        }

        override var mouseDownCanMoveWindow: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { shown && super.hitTest(point) != nil ? self : nil }
        override func mouseDown(with event: NSEvent) { onClick() }
        override func scrollWheel(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {}
    }

    func makeNSView(context: Context) -> BlurView { BlurView() }
    func updateNSView(_ v: BlurView, context: Context) { v.onClick = onClick; v.show(shown, picture) }
}

/// The layer over the whole main window. It follows the mini player by itself, so the pages are not redrawn when it opens.
struct MiniPlayerOverlay: View {
    @ObservedObject var mini: MiniPlayer
    let player: NowPlayingBridge
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            WindowBlur(shown: mini.cardOpen, picture: mini.backdrop) { mini.closeCard() }
                .accessibilityHidden(true)
            if mini.cardOpen {
                MiniPlayerCard(player: player, mini: mini, accent: accent)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82), value: mini.cardOpen)
    }
}

struct MiniPlayerCard: View {
    @ObservedObject var player: NowPlayingBridge
    let mini: MiniPlayer
    @EnvironmentObject private var ambience: Ambience
    let accent: Color

    var body: some View {
        let s = player.state
        VStack(spacing: 16) {
            HStack {
                IconControl(symbol: "pip.exit", size: 14) { mini.openWindow() }
                    .help("Открепить в отдельное окошко (⌃⌥⌘M)")
                Spacer()
                IconControl(symbol: "xmark", size: 13) { mini.closeCard() }
                    .keyboardShortcut(.cancelAction)
                    .help("Закрыть (Esc)")
            }
            if SQDesign.look == .ribs, !XRayEngine.unavailable {
                // the record on a lit pane, the title in pencil
                RecordView(clock: player.clock, flow: player.flow, bars: ambience.bars, liked: s.liked, track: s.trackURL?.absoluteString ?? "")
                    .frame(width: 264, height: 264).padding(8).frame(maxWidth: .infinity).background(Color(hex: RibsColor.lamp))
                FlowSwap(player.flow, key: key(s)) { RibsNames(state: s, size: 34, width: 324, alignment: .center) }.help(s.title)
            } else {
                ArtworkView(url: Artwork.sized(s.artworkURL, "t500x500"), radius: SQDesign.look == .gothic ? 1 : SQDesign.look == .ribs ? 4 : 18, flow: player.flow)
                    .frame(width: 248, height: 248)
                    .pulseGlow(accent, radius: 30)
                FlowSwap(player.flow, key: key(s)) { TrackNames(state: s, size: 19, alignment: .center).frame(maxWidth: .infinity) }
            }
            LayoutIsland { PlayerProgressRow(clock: player.clock, flow: player.flow, bars: ambience.bars, accent: accent) { player.seek(to: $0) } }
                .frame(height: 30)
            // Play stays in the middle, whatever stands on the sides
            ZStack {
                HStack(spacing: 16) {
                    IconControl(symbol: "backward.fill", size: 16) { player.send(.previous) }.help("Предыдущий трек")
                    PlayButton(playing: s.playing, accent: accent) { player.send(.toggle) }
                    IconControl(symbol: "forward.fill", size: 16) { player.send(.next) }.help("Следующий трек")
                }
                HStack(spacing: 4) {
                    LikeButton(liked: s.liked, accent: accent) { player.toggleLike() }
                        .disabled(!s.canLike).opacity(s.canLike ? 1 : 0.35)
                    AddPlayingButton(queue: player.queue, book: player.trackActions.playlists)
                    Spacer()
                    SleepButton(sleep: player.sleep, canEndWithTrack: s.hasTrack && s.duration > 0, accent: accent)
                }
            }
            .disabled(!s.hasTrack)
        }
        .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 24)
        .frame(width: 372)
        .presetPanel(radius: 30, opacity: SQDesign.look == .classic ? 0.86 : 0.97)
        // the shadow of the panel's shape only: on the card itself every cover and letter would cast one too
        .background(RoundedRectangle(cornerRadius: SQDesign.look == .classic ? 30 : 12, style: .continuous).fill(Palette.surface)
            .padding(6).shadow(color: Palette.shade(0.45), radius: 30, y: 14))
        .contentShape(Rectangle())
    }
}

// MARK: The small window

/// Tells when the pointer is over the view, also while another app is in front (SwiftUI's hover may stay silent then).
private struct PointerWatch: NSViewRepresentable {
    let onChange: (Bool) -> Void
    final class WatchView: NSView {
        var onChange: (Bool) -> Void = { _ in }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { onChange(true) }
        override func mouseExited(with event: NSEvent) { onChange(false) }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> WatchView { WatchView() }
    func updateNSView(_ v: WatchView, context: Context) { v.onChange = onChange }
}

/// Thin progress line with the times, the only part of the small window that redraws every second.
private struct MiniProgress: View {
    @ObservedObject var clock: PlaybackClock
    let flow: TrackFlow
    let accent: Color
    let seek: (Double) -> Void
    var body: some View {
        HStack(spacing: 6) {
            time(clock.position)
            SmoothWaveSeekBar(clock: clock, flow: flow, bars: [], accent: accent, style: .line, onSeek: seek).frame(height: 16)
            time(clock.duration)
        }
    }
    private func time(_ t: Double) -> some View {
        Text(Clock.format(t)).font(.sqMono(9.5)).monospacedDigit().foregroundStyle(Palette.textMuted).fixedSize()
    }
}

/// The song's place, alone (it changes every second).
private struct MiniClock: View {
    @ObservedObject var clock: PlaybackClock
    var body: some View { Text(Clock.format(clock.position)).font(.sq(13, .semibold)).monospacedDigit().foregroundStyle(Palette.textPrimary).fixedSize() }
}

struct MiniPlayerWindowView: View {
    @ObservedObject var player: NowPlayingBridge
    @ObservedObject var theme: ThemeManager
    @ObservedObject var ambience: Ambience
    let mini: MiniPlayer
    @State private var over = false

    var body: some View {
        Group { if SQDesign.look == .ribs, !XRayEngine.unavailable { ribs } else { standard } }
            .background(PointerWatch { over = $0 })
            .environment(\.playingArtwork, ambience.playingArtwork)
            .preferredColorScheme(SQDesign.tokens.light ? .light : .dark)
            .id(theme.preset)                             // a new preset re-creates everything, as in the main window
    }

    /// "На рёбрах": the record on its lit pane, the names and the buttons on the rail, the spine along the bottom.
    private var ribs: some View {
        let s = player.state, accent = theme.effectiveAccent
        return HStack(spacing: 0) {
            RecordView(clock: player.clock, flow: player.flow, bars: ambience.bars, liked: s.liked, track: s.trackURL?.absoluteString ?? "")
                .frame(width: 104, height: 104)
                .frame(width: 114, height: MiniPlayer.size.height - 4).background(Color(hex: RibsColor.lamp))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { mini.backToMain() }
                .help("Двойной клик: открыть SoundQuar")
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 2) {
                    FlowSwap(player.flow, key: key(s)) {
                        RibsNames(state: s, size: 25, width: over || AppMode.preview ? 164 : 206).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .help(s.title)
                    if over || AppMode.preview {
                        corner("macwindow", "Вернуться в SoundQuar") { mini.backToMain() }
                        corner("xmark", "Закрыть") { mini.closeWindow() }
                    }
                }
                HStack(spacing: 2) {
                    IconControl(symbol: "backward.fill", size: 12) { player.send(.previous) }
                    PlayButton(playing: s.playing, accent: accent) { player.send(.toggle) }
                        .scaleEffect(0.64).frame(width: 32, height: 30)
                    IconControl(symbol: "forward.fill", size: 12) { player.send(.next) }
                    LikeButton(liked: s.liked, accent: accent, size: 13) { player.toggleLike() }
                        .disabled(!s.canLike).opacity(s.canLike ? 1 : 0.35)
                    SleepButton(sleep: player.sleep, canEndWithTrack: s.hasTrack && s.duration > 0, accent: accent)
                    Spacer(minLength: 0)
                    MiniClock(clock: player.clock)
                }
                .disabled(!s.hasTrack)
                .frame(height: 32)
                SpineSeekBar(clock: player.clock, flow: player.flow, bars: ambience.bars) { player.seek(to: $0) }.frame(height: 25)
            }
            .padding(.leading, 9).padding(.trailing, 10).padding(.top, 2).padding(.bottom, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(hex: RibsColor.rail))
        }
        .frame(width: MiniPlayer.size.width - 4, height: MiniPlayer.size.height - 4)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.divider, lineWidth: 1).allowsHitTesting(false))
        .padding(2)
    }

    private var standard: some View {
        let s = player.state, accent = theme.effectiveAccent
        return HStack(spacing: 12) {
            ArtworkView(url: Artwork.sized(s.artworkURL, "t200x200"), radius: SQDesign.look == .gothic ? 1 : SQDesign.look == .ribs ? 4 : 10, flow: player.flow)
                .frame(width: 88, height: 88)
                .onTapGesture(count: 2) { mini.backToMain() }
                .help("Двойной клик: открыть SoundQuar")
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 2) {
                    FlowSwap(player.flow, key: key(s)) { TrackNames(state: s, size: 13.5).frame(maxWidth: .infinity, alignment: .leading) }
                    if over || AppMode.preview {
                        corner("macwindow", "Вернуться в SoundQuar") { mini.backToMain() }
                        corner("xmark", "Закрыть") { mini.closeWindow() }
                    }
                }
                MiniProgress(clock: player.clock, flow: player.flow, accent: accent) { player.seek(to: $0) }
                HStack(spacing: 4) {
                    LikeButton(liked: s.liked, accent: accent, size: 13) { player.toggleLike() }
                        .disabled(!s.canLike).opacity(s.canLike ? 1 : 0.35)
                    Spacer(minLength: 0)
                    IconControl(symbol: "backward.fill", size: 12) { player.send(.previous) }
                    PlayButton(playing: s.playing, accent: accent) { player.send(.toggle) }
                        .scaleEffect(0.72).frame(width: 34, height: 34)
                    IconControl(symbol: "forward.fill", size: 12) { player.send(.next) }
                    Spacer(minLength: 0)
                    SleepButton(sleep: player.sleep, canEndWithTrack: s.hasTrack && s.duration > 0, accent: accent)
                }
                .disabled(!s.hasTrack)
            }
        }
        .padding(12)
        .frame(width: MiniPlayer.size.width - 4, height: MiniPlayer.size.height - 4)
        .presetPanel(radius: 18, opacity: 0.97, corners: false)
        .padding(2)                                   // room for the outline
    }

    private func corner(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.textSecondary)
                .frame(width: 20, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }
}
