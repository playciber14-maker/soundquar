import SwiftUI

private struct PlayingArtworkKey: EnvironmentKey { static let defaultValue: URL? = nil }
extension EnvironmentValues {
    /// Cover of the playing track (set by RootView).
    var playingArtwork: URL? {
        get { self[PlayingArtworkKey.self] }
        set { self[PlayingArtworkKey.self] = newValue }
    }
}

private struct PlayingPageKey: EnvironmentKey { static let defaultValue: URL? = nil }
extension EnvironmentValues {
    /// Page of the playing track (set by RootView).
    var playingPage: URL? {
        get { self[PlayingPageKey.self] }
        set { self[PlayingPageKey.self] = newValue }
    }
}

/// Remote artwork with a soft placeholder. Gothic shows covers black and white with photocopy grain;
/// creepy cute shows them in big pixels with a pink dot screen. Both turn normal on hover and for the
/// playing track.
struct ArtworkView: View {
    let url: URL?
    var radius: CGFloat = 16
    /// The cover of the playing track: a change of track is drawn as a wave.
    var flow: TrackFlow?
    @Environment(\.playingArtwork) private var playing
    @State private var hover = false
    @State private var color: CGImage?
    @State private var alt: CGImage?          // black and white (gothic) or tiny pixels (creepy cute)
    @State private var splitImage: CGImage?   // Glitchcore's colour-split version, made on first hover / play
    @State private var loadedURL: URL?        // the address the pictures above belong to

    init(url: URL?, radius: CGFloat = 16, flow: TrackFlow? = nil) {
        self.url = url
        self.radius = radius
        self.flow = flow
        _loadedURL = State(initialValue: url)
        // a picture made before (this page shown earlier) appears at once, without the placeholder
        _color = State(initialValue: ImageCache.shared.cached(url, .color))
        _alt = State(initialValue: Self.altVariant.flatMap { ImageCache.shared.cached(url, $0) })
        _splitImage = State(initialValue: SQDesign.look == .glitch ? ImageCache.shared.cached(url, .split) : nil)
    }

    /// The version of every cover the current preset shows (nil: the colour picture only).
    static var presetVariant: ImageCache.Variant? { altVariant }
    private static var altVariant: ImageCache.Variant? {
        switch SQDesign.look { case .gothic: return .mono; case .cute: return .tiny; case .glitch: return .hot; case .ribs: return .film; case .classic, .y2k: return nil }
    }
    private var isPlaying: Bool { Artwork.base(url) != nil && Artwork.base(url) == Artwork.base(playing) }
    /// The black-and-white / pixel version is shown unless hovered or playing.
    private var showAlt: Bool {
        if SQDesign.look == .glitch { return true }          // always blown-out; hover/playing adds the split
        return Self.altVariant != nil && !hover && !isPlaying
    }
    /// Glitchcore: violet and green copies slip sideways on hover and on the playing cover.
    private var split: Bool { SQDesign.look == .glitch && (hover || isPlaying) }
    private var shape: SoftRect { SoftRect(radius: radius) }
    /// The picture that is seen now (nil: still loading).
    private var seen: CGImage? { split ? splitImage ?? alt : showAlt ? alt : color }

    var body: some View {
        ZStack {
            if let color {
                Image(decorative: color, scale: 1).resizable().scaledToFill()
            } else {
                ZStack {
                    Palette.surface
                    Image(systemName: "music.note").font(.sq(26)).foregroundStyle(Palette.textMuted)
                }
            }
            if let alt {
                Group {
                    if SQDesign.look == .cute {
                        Image(decorative: alt, scale: 1).resizable().interpolation(.none)
                            .overlay(DotGrid(color: Color(hex: 0xff4f9a).opacity(0.28), step: 5))
                    } else {
                        Image(decorative: alt, scale: 1).resizable().scaledToFill()
                    }
                }
                .opacity(showAlt ? 1 : 0)
                if split, let splitImage {
                    Image(decorative: splitImage, scale: 1).resizable().scaledToFill()
                        .transition(.opacity)
                }
            }
            if SQDesign.look == .y2k, flow == nil { GlossShine() }
        }
        .clipShape(shape)
        .overlay {
            if let flow {                    // rounds its own corners: a mask over it would cost a pass on every frame
                CoverWave(flow: flow, url: loadedURL, picture: seen, film: SQDesign.look == .ribs ? alt : nil, radius: radius)
                    .overlay { if SQDesign.look == .y2k { GlossShine().clipShape(shape) } }
            }
        }
        .overlay {
            if SQDesign.monochromeArt {
                GrainOverlay().opacity(showAlt ? 0.55 : 0.15).clipShape(shape).allowsHitTesting(false)
            }
        }
        .overlay(shape.stroke(Palette.ink.opacity(0.07), lineWidth: 1))
        .animation(.easeOut(duration: 0.3), value: showAlt)
        .animation(.easeOut(duration: 0.12), value: split)
        .task(id: split) {
            if split, splitImage == nil { splitImage = await ImageCache.shared.load(url, .split) }
        }
        .pageHover { hover = $0 }
        .task(id: url) {
            // The same view can be given another cover (the player bar on a track change): @State keeps the
            // old pictures, so drop the ones made for a different address before loading the new ones.
            if loadedURL != url {
                loadedURL = url
                color = ImageCache.shared.cached(url, .color)
                alt = Self.altVariant.flatMap { ImageCache.shared.cached(url, $0) }
                splitImage = SQDesign.look == .glitch ? ImageCache.shared.cached(url, .split) : nil
            }
            if color == nil { color = await ImageCache.shared.load(url, .color) }
            if alt == nil, let v = Self.altVariant { alt = await ImageCache.shared.load(url, v) }
            if split, splitImage == nil { splitImage = await ImageCache.shared.load(url, .split) }
        }
    }
}

struct TrackCard: View {
    /// Corner radius of card covers in the current preset.
    static var cardRadius: CGFloat {
        switch SQDesign.look { case .gothic: return 1; case .cute: return 0; case .glitch: return 3; case .ribs: return 4; case .y2k: return 16; case .classic: return 18 }
    }

    let track: Track
    let accent: Color
    var size: CGFloat = 190
    private var shadowColor: Color {
        switch SQDesign.look {
        case .y2k: return Color(hex: 0x1f4fd8).opacity(hover ? 0.35 : 0.18)
        case .glitch: return Color(hex: 0xb026ff).opacity(hover ? 0.7 : 0.3)
        case .ribs: return Color(hex: RibsColor.ink).opacity(hover ? 0.32 : 0.16)
        default: return .black.opacity(0.35)
        }
    }
    let onOpen: () -> Void
    @State private var hover = false

    var body: some View {
        if SQDesign.look == .ribs { RibsTrackCard(track: track, size: size, onOpen: onOpen) } else { plain }
    }

    private var plain: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    ArtworkView(url: Artwork.sized(track.artworkURL ?? track.artistAvatarURL), radius: Self.cardRadius)
                        .frame(width: size, height: size)
                        .overlay {
                            switch SQDesign.look {
                            case .gothic: Rectangle().stroke(Color(white: hover ? 1 : 0.3), lineWidth: 1)
                            case .cute: PixelRect(step: 5).stroke(Palette.ornament, lineWidth: 2)
                            case .y2k: RoundedRectangle(cornerRadius: Self.cardRadius, style: .continuous)
                                .stroke(Palette.ornament, lineWidth: hover ? 3 : 2)
                            case .glitch: Rectangle().stroke(hover ? Palette.defaultAccent : Palette.defaultAccent.opacity(0.3), lineWidth: 1)
                            case .ribs, .classic: EmptyView()
                            }
                        }
                        .shadow(color: shadowColor, radius: 14, y: SQDesign.look == .glitch ? 0 : 8)
                    if hover {
                        Circle().fill(Color.white).frame(width: 52, height: 52)
                            .overlay(Image(systemName: "play.fill").font(.sq(18)).foregroundStyle(.black).offset(x: 2))
                            .shadow(radius: 10)
                            .transition(.opacity)
                    }
                }
                Text(track.title.isEmpty ? "Без названия" : track.title)
                    .font(.sq(14, .semibold)).foregroundStyle(Palette.textPrimary).lineLimit(1)
                Text(track.artist)
                    .font(.sq(12.5)).foregroundStyle(Palette.textMuted).lineLimit(1)
            }
            .frame(width: size, alignment: .leading)
        }
        .buttonStyle(.plain)
        .pageHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .trackQueueMenu(track)
    }
}

struct PlaylistCard: View {
    let item: PlaylistItem
    let accent: Color
    var size: CGFloat = 190
    let onOpen: () -> Void
    var onPlay: (() -> Void)? = nil
    @State private var hover = false

    var body: some View {
        if SQDesign.look == .ribs { RibsPlaylistCard(item: item, size: size, onOpen: onOpen, onPlay: onPlay) } else { plain }
    }

    private var plain: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    ArtworkView(url: Artwork.sized(item.artworkURL), radius: TrackCard.cardRadius)
                        .frame(width: size, height: size)
                        .shadow(color: SQDesign.look == .ribs ? .black.opacity(0.14) : Palette.shade(0.35), radius: 14, y: 8)
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 6) {
                                if item.isAlbum { Chip(text: "АЛЬБОМ", symbol: "opticaldisc") }
                                if !item.isPublic { Chip(text: nil, symbol: "lock.fill") }
                            }
                            .padding(10)
                        }
                    Chip(text: "\(item.trackCount)", symbol: "music.note.list").padding(10)
                }
                .scaleEffect(hover ? 1.02 : 1)
                Text(item.title.isEmpty ? "Без названия" : item.title)
                    .font(.sq(14, .semibold)).foregroundStyle(Palette.textPrimary).lineLimit(1)
                Text(item.ownerName)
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

/// The round ▶ shown over a playlist cover on hover: plays the whole playlist (the card itself opens its page).
struct CoverPlayButton: View {
    let accent: Color
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "play.fill").font(.system(size: 17, weight: .bold))
                .foregroundStyle(Palette.onAccent)
                .frame(width: 46, height: 46)
                .background(Circle().fill(SQDesign.look == .classic ? accent : Palette.defaultAccent))
                .shadow(color: Palette.shade(0.35), radius: 8, y: 3)
                .scaleEffect(hover ? 1.08 : 1)
        }
        .buttonStyle(.plain)
        .pageHover { hover = $0 }
        .help("Играть весь плейлист")
    }
}

struct ArtistCard: View {
    let artist: Artist
    let onOpen: () -> Void
    @State private var hover = false

    var body: some View {
        if SQDesign.look == .ribs { RibsArtistCard(artist: artist, size: 170, onOpen: onOpen) } else { plain }
    }

    private var plain: some View {
        Button(action: onOpen) {
            VStack(spacing: 10) {
                ArtworkView(url: Artwork.sized(artist.avatarURL), radius: SQDesign.look == .classic ? 70 : TrackCard.cardRadius)
                    .frame(width: 124, height: 124)
                    .shadow(color: SQDesign.look == .ribs ? .black.opacity(0.14) : Palette.shade(0.35), radius: 12, y: 6)
                    .scaleEffect(hover ? 1.04 : 1)
                Text(artist.name).font(.sq(14, .semibold))
                    .foregroundStyle(Palette.textPrimary).lineLimit(1)
                HStack(spacing: 4) {
                    Image(systemName: "person.2").font(.sq(10))
                    Text(Compact.format(artist.followers)).font(.sq(12))
                }
                .foregroundStyle(Palette.textMuted)
            }
            .frame(width: 132)
        }
        .buttonStyle(.plain)
        .pageHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

/// Photocopy speckle over a cover (gothic).
struct GrainOverlay: View {
    var body: some View {
        if let img = GrainTexture.frames(size: CGSize(width: 160, height: 160), count: 1).first {
            Image(decorative: img, scale: 1).resizable(resizingMode: .tile).interpolation(.none)
        }
    }
}

/// Small dark pill used for badges on artwork.
struct Chip: View {
    let text: String?
    let symbol: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.sq(10, .semibold))
            if let text { Text(text).font(.sq(11, .semibold)).tracking(text.allSatisfy { $0.isNumber } ? 0 : 1) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9).frame(height: 24)
        .background(Capsule().fill(Color.black.opacity(0.55)))
    }
}

/// "Синхронизировано" / "Обновляю…" / "Показаны данные от …" under a page title.
struct SyncPill: View {
    let refreshing: Bool
    let shownFrom: Date?
    let error: String?

    static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.doesRelativeDateFormatting = true
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        let (symbol, text, color): (String?, String, UInt32) = {
            if refreshing { return (nil, "Обновляю…", 0xc4b5fd) }
            if let d = shownFrom { return ("clock.arrow.circlepath", "Показаны данные от \(Self.time.string(from: d))", 0xfcd34d) }
            return ("checkmark", "Синхронизировано", 0x6ee7b7)
        }()
        HStack(spacing: 7) {
            if let symbol { Image(systemName: symbol).font(.sq(11, .bold)) }
            else { ProgressView().controlSize(.mini) }
            Text(text).font(.sq(12.5, .medium))
        }
        .foregroundStyle(Palette.tone(color))
        .padding(.horizontal, 14).frame(height: 30)
        .background(Capsule().fill(Palette.tone(color, opacity: 0.12)))
        .overlay(Capsule().stroke(Palette.tone(color, opacity: 0.3), lineWidth: 1))
        .help(error.map { "Не удалось обновить: \($0)" } ?? "")
    }
}

/// Tiny versions of covers (creepy cute shows them scaled up without smoothing: big pixels). Pages get
/// them from ImageCache; `shrink` is the same for an NSImage (self-test).
enum CoverPixels {
    static let cells = 18

    /// The image drawn into `n` × `n` pixels (centre crop).
    static func shrink(_ image: NSImage, to n: Int) -> NSImage? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let s = image.size, side = min(s.width, s.height)
        image.draw(in: NSRect(x: 0, y: 0, width: n, height: n),
                   from: NSRect(x: (s.width - side) / 2, y: (s.height - side) / 2, width: side, height: side),
                   operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: NSSize(width: n, height: n))
        out.addRepresentation(rep)
        return out
    }
}

/// One track as a list row: optional number or date on the left, cover, title and artist, a value on
/// the right (duration, plays…). The playing track is highlighted.
struct TrackRow: View {
    let track: Track
    var lead: String? = nil
    var trailing: String? = nil
    var playing = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        if SQDesign.look == .ribs { RibsTrackRow(track: track, lead: lead, trailing: trailing, playing: playing, action: action) } else { plain }
    }

    private var plain: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let lead {
                    Text(lead).font(.sqMono(12.5)).foregroundStyle(playing ? Palette.accent2 : Palette.textMuted)
                        .frame(minWidth: 26, alignment: .trailing).lineLimit(1)
                }
                ArtworkView(url: Artwork.sized(track.artworkURL ?? track.artistAvatarURL), radius: coverRadius)
                    .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title.isEmpty ? "Без названия" : track.title)
                        .font(.sq(14.5, .medium)).foregroundStyle(playing ? Palette.accent2 : Palette.textPrimary).lineLimit(1)
                    Text(SQDesign.look == .gothic ? track.artist.uppercased() : track.artist)
                        .font(SQDesign.look == .gothic ? .custom("Menlo", size: 11) : .sq(13))
                        .foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing).font(.sqMono(12)).foregroundStyle(Palette.textMuted).lineLimit(1)
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 10)
            .background(rowBackground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { hover = $0 }
        .trackQueueMenu(track)
    }

    private var coverRadius: CGFloat {
        switch SQDesign.look { case .gothic: return 1; case .cute: return 0; case .glitch, .ribs: return 3; case .classic, .y2k: return 10 }
    }

    @ViewBuilder private var rowBackground: some View {
        switch SQDesign.look {
        case .gothic:
            Rectangle().fill(Palette.ink.opacity(hover || playing ? 0.08 : 0))
                .overlay(alignment: .leading) { if hover || playing { Rectangle().fill(Color.white).frame(width: 2) } }
        case .cute:
            PixelRect(step: 3).fill(Color(hex: 0xffb3d1).opacity(hover || playing ? 0.45 : 0))
        case .y2k:
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: 0xb9d4ff).opacity(hover || playing ? 0.5 : 0))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.ornament.opacity(playing ? 0.8 : 0), lineWidth: 1.5))
        case .glitch:
            Rectangle().fill(Palette.accent2.opacity(hover || playing ? 0.14 : 0))
                .overlay(alignment: .leading) { if hover || playing { Rectangle().fill(Palette.defaultAccent).frame(width: 2) } }
        case .ribs:
            Rectangle().fill(Palette.ornament.opacity(hover || playing ? 0.07 : 0))
                .overlay(alignment: .leading) { if playing { Rectangle().fill(Palette.defaultAccent).frame(width: 3) } }
        case .classic:
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.ink.opacity(hover || playing ? 0.07 : 0))
        }
    }
}
