import SwiftUI

/// Floating native player bar. It mirrors the site's player (title, progress) and presses its buttons.
/// The track's waveform is the progress bar: click or drag on it to seek.
struct PlayerBar: View {
    @ObservedObject var player: NowPlayingBridge
    @ObservedObject var nav: NavigationModel
    @EnvironmentObject private var ambience: Ambience
    let mini: MiniPlayer
    let now: NowScreen
    let accent: Color

    static let height: CGFloat = 122

    var body: some View {
        let s = player.state
        VStack(spacing: 8) {
            // in a narrow window the names, the volume slider and the gaps get smaller, so every button stays in sight;
            // in the narrowest one the "open on the site" button steps out
            ViewThatFits(in: .horizontal) { row(s, .full); row(s, .compact); row(s, .tight) }

            // its own layout root: its once-a-second change must not re-lay out the page under the bar
            LayoutIsland { PlayerProgressRow(clock: player.clock, flow: player.flow, bars: ambience.bars, accent: accent) { player.seek(to: $0) } }
                .frame(height: 30)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .frame(height: Self.height)
        .modifier(PlayerBarFrame())
    }

    enum Fit { case full, compact, tight }

    private func row(_ s: TrackState, _ fit: Fit) -> some View {
        let compact = fit != .full
        return HStack(spacing: compact ? 12 : 16) {
            BarCover(url: Artwork.sized(s.artworkURL, "t200x200"), radius: SQDesign.look == .gothic ? 1 : SQDesign.look == .ribs ? 4 : 12, flow: player.flow, now: now, under: now.under)
                .pulseGlow(accent, radius: 14)

            let wide: CGFloat = fit == .full ? 200 : (fit == .compact ? 110 : 96)
            FlowSwap(player.flow, key: s.trackURL?.absoluteString ?? s.title) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(.sqDisplay(15, .semibold))
                        .foregroundStyle(Palette.textPrimary).lineLimit(1)
                    Text(SQDesign.look == .gothic ? s.artist.uppercased() : s.artist)
                        .font(SQDesign.look == .gothic ? .custom("Menlo", size: 11) : .sq(12.5))
                        .foregroundStyle(Palette.textMuted).lineLimit(1)
                }
                .frame(width: wide, alignment: .leading)
            }
            .frame(width: wide, alignment: .leading)
            .opacity(s.skipping ? 0.4 : 1)
            .animation(.easeOut(duration: 0.12), value: s.skipping)

            HStack(spacing: 2) {
                if s.canLike { LikeButton(liked: s.liked, accent: accent) { player.toggleLike() } }
                AddPlayingButton(queue: player.queue, book: player.trackActions.playlists)
            }

            Spacer(minLength: 6)

            // shuffle and repeat on the left, the sleep timer and the queue on the right: as wide, so Play stays in the middle
            HStack(spacing: fit == .full ? 16 : 10) {
                ShuffleToggle(on: s.shuffle, accent: accent) { player.setShuffle(!player.shuffleWanted) }
                    .disabled(!s.canShuffle)
                    .opacity(s.canShuffle ? 1 : 0.35)
                RepeatToggle(mode: s.repeatMode, accent: accent) { player.cycleRepeat() }
                    .disabled(!s.canShuffle)
                    .opacity(s.canShuffle ? 1 : 0.35)
                control("backward.fill", 15) { player.send(.previous) }
                PlayButton(playing: s.playing, accent: accent) { player.send(.toggle) }
                control("forward.fill", 15) { player.send(.next) }
                SleepButton(sleep: player.sleep, canEndWithTrack: s.hasTrack && s.duration > 0, accent: accent)
                QueueButton(presence: player.presence, accent: accent) { player.toggleQueue() }
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                control(VolumeMath.symbol(volume: player.volume, muted: player.muted), 13) { player.toggleMute() }
                    .help(player.muted ? "Включить звук" : "Выключить звук")
                let shown = player.muted ? 0 : player.volume
                VolumeSlider(value: shown, maximum: VolumeMath.maximum, accent: accent) { v, done in
                    player.setVolume(v, commit: done)
                }
                .frame(width: compact ? 56 : 84)
                .help("Громкость SoundQuar")
                if !compact {
                    Text("\(VolumeMath.percent(shown))%")
                        .font(.sqMono(11)).monospacedDigit()
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 38, alignment: .leading)
                }
                if fit != .tight {          // in the narrowest window it is opened from Settings and with ⇧⌘E
                    EqualizerButton(eq: player.equalizer, presence: player.presence, accent: accent) { player.toggleEqualizer() }
                    control("arrow.up.right", 14) { nav.openURL(s.trackURL) }
                        .help("Открыть трек на сайте")
                }
                control("pip.enter", 14) { mini.openCard() }
                    .help("Мини-плеер (⇧⌘M)")
            }
            .frame(width: compact ? nil : 250, alignment: .trailing)
        }
    }

    private func control(_ symbol: String, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        IconControl(symbol: symbol, size: size, action: action)
    }
}

/// The bar floats over the page as a panel; in "На рёбрах" it is the lower rail of the light table, edge to edge.
private struct PlayerBarFrame: ViewModifier {
    func body(content: Content) -> some View {
        if SQDesign.look == .ribs {
            content.background(Color(hex: RibsColor.rail))
                .overlay(alignment: .top) { Rectangle().fill(Palette.divider).frame(height: 1.5).allowsHitTesting(false) }
        } else {
            content.presetPanel(radius: 30, opacity: SQDesign.look == .classic ? 0.86 : 0.97)
                .shadow(color: Palette.shade(0.45), radius: 24, y: 10)
        }
    }
}

/// Shuffle on/off: the accent colour and a dot under it while on.
struct ShuffleToggle: View {
    let on: Bool
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: "shuffle").font(.system(size: 14, weight: .semibold))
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
        .help(on ? "Перемешивание включено: выключить" : "Играть вперемешку")
    }
}

/// The big Play/Pause button in the preset's style: a white block (Готика), a round button with
/// eyes that blink now and then (Creepy cute), an accent circle (Классика).
struct PlayButton: View {
    let playing: Bool
    let accent: Color
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack {
                switch SQDesign.look {
                case .gothic:
                    Rectangle().fill(hover ? Color.black : Color.white)
                        .overlay(Rectangle().stroke(Color.white, lineWidth: 1))
                    Rectangle().stroke(Color(white: 0.45), lineWidth: 1).padding(-4)
                case .cute:
                    PixelRect(step: 4).fill(accent).overlay(PixelRect(step: 4).stroke(Palette.ornament, lineWidth: 2))
                    BlinkEyesLayer(color: NSColor(Palette.onAccent))
                        .frame(width: 18, height: 6)
                        .offset(y: -12)
                case .y2k:
                    AquaGloss(color: accent, pressed: hover)
                case .glitch:
                    Circle().fill(accent).overlay(Circle().stroke(Palette.accent2, lineWidth: 2).offset(x: -2))
                case .ribs, .classic:
                    Circle().fill(accent)
                }
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.sq(SQDesign.look == .cute ? 15 : 18, .bold))
                    .foregroundStyle(SQDesign.look == .gothic && hover ? Color.white : Palette.onAccent)
                    .offset(y: SQDesign.look == .cute ? 4 : 0)
            }
            .frame(width: 46, height: 46)
            .pulseGlow(accent, radius: 18)
            .scaleEffect(SQDesign.look == .cute && hover ? 1.08 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.5), value: hover)
        }
        .buttonStyle(.plain)
        .help(playing ? "Пауза" : "Играть")
        .onHover { hover = $0 }
    }
}

/// Two eyes that blink every few seconds, animated by Core Animation (no work for the app in between).
struct BlinkEyesLayer: NSViewRepresentable {
    var color: NSColor

    final class EyesView: NSView {
        let eyes = CALayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(eyes)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func build(_ color: NSColor) {
            eyes.sublayers?.forEach { $0.removeFromSuperlayer() }
            eyes.frame = bounds
            for x in [0, bounds.width - 4] {
                let e = CALayer(); e.frame = CGRect(x: x, y: 0, width: 4, height: bounds.height)
                e.cornerRadius = 2; e.backgroundColor = color.cgColor
                eyes.addSublayer(e)
            }
            let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
            blink.values = [1, 1, 0.15, 1]; blink.keyTimes = [0, 0.94, 0.97, 1]
            blink.duration = 4.2; blink.repeatCount = .infinity; blink.isRemovedOnCompletion = false
            eyes.add(blink, forKey: "blink")
        }
        override func layout() { super.layout(); build(color ?? .black) }
        var color: NSColor?
    }

    func makeNSView(context: Context) -> EyesView { EyesView() }
    func updateNSView(_ v: EyesView, context: Context) {
        if v.color != color { v.color = color; v.needsLayout = true }
    }
}

struct IconControl: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.sq(size, .semibold))
                .foregroundStyle(PresetHighlight.foreground(active: false, hover: hover))
                .frame(width: 34, height: 34)
                .background(PresetHighlight(active: false, hover: hover, accent: Palette.defaultAccent, round: true))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Horizontal volume slider from 0 to `maximum` (2 = 200%): changes live while dragging, saves when
/// released. A tick marks 100%, the part above it is amber, and it snaps to 100% when close.
struct VolumeSlider: View {
    let value: Double
    var maximum: Double = 2
    let accent: Color
    let onChange: (Double, Bool) -> Void
    @State private var hover = false
    @State private var dragging = false

    private func valueAt(_ x: CGFloat, width w: CGFloat) -> Double {
        let v = min(maximum, max(0, Double(x / w) * maximum))
        return abs(v - 1) < 0.04 ? 1 : v
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let f = CGFloat(min(1, value / maximum))
            let one = CGFloat(1 / maximum)                 // where 100% is on the track
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.ink.opacity(0.14)).frame(height: 4)
                Capsule().fill(hover || dragging ? accent : Palette.textSecondary)
                    .frame(width: max(4, w * min(f, one)), height: 4)
                if f > one {
                    Capsule().fill(Color(hex: 0xfbbf24)).frame(width: w * (f - one) + 2, height: 4)
                        .offset(x: w * one - 2)
                }
                if maximum > 1 {
                    Rectangle().fill(Palette.ink.opacity(0.55)).frame(width: 1.5, height: 9).offset(x: w * one - 0.75)
                }
                if hover || dragging {
                    Circle().fill(Color.white).frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.4), radius: 3)
                        .offset(x: max(0, w * f - 5.5))
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in dragging = true; onChange(valueAt(g.location.x, width: w), false) }
                .onEnded { g in dragging = false; onChange(valueAt(g.location.x, width: w), true) })
            .onHover { hover = $0 }
        }
        .frame(height: 16)
    }
}

/// Time and waveform of the player bar: the only part that redraws every second while a track plays.
struct PlayerProgressRow: View {
    @ObservedObject var clock: PlaybackClock
    let flow: TrackFlow
    let bars: [Double]
    let accent: Color
    let seek: (Double) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(Clock.format(clock.position)).font(.sqMono(10.5)).monospacedDigit()
                .foregroundStyle(Palette.textMuted).frame(width: 40, alignment: .trailing)
            if SQDesign.look == .ribs, !XRayEngine.unavailable {
                SpineSeekBar(clock: clock, flow: flow, bars: bars, onSeek: seek).frame(height: 28)
            } else {
                SmoothWaveSeekBar(clock: clock, flow: flow, bars: bars, accent: accent, onSeek: seek).frame(height: 30)
            }
            Text(Clock.format(clock.duration)).font(.sqMono(10.5)).monospacedDigit()
                .foregroundStyle(Palette.textMuted).frame(width: 40, alignment: .leading)
        }
    }
}

/// The player bar's place at the bottom of the window; the bar steps aside while the player card is open.
struct PlayerBarSlot: View {
    @ObservedObject var mini: MiniPlayer
    /// Under the big screen the bar is not drawn.
    @ObservedObject var under: NowUnder
    let now: NowScreen
    let player: NowPlayingBridge
    let nav: NavigationModel
    let accent: Color
    var body: some View {
        ZStack {
            if !mini.cardOpen, !under.covered {
                PlayerBar(player: player, nav: nav, mini: mini, now: now, accent: accent)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: mini.cardOpen)
    }
}
