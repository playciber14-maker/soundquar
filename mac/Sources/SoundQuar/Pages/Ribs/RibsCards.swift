import SwiftUI

// Cards and rows of "На рёбрах". The other presets draw theirs in TrackCard.swift.

/// Is this the playing track? By its page, so two tracks with one cover are not both lit.
private func plays(_ t: Track, _ page: URL?) -> Bool {
    guard let page, let u = t.permalinkURL else { return false }
    return NavigationModel.samePage(u, page)
}

/// "▶" in the middle of a record under the pointer.
struct DiscPlayMark: View {
    var size: CGFloat = 46
    var body: some View {
        Circle().fill(Color(hex: RibsColor.lamp)).frame(width: size, height: size)
            .overlay(Image(systemName: "play.fill").font(.system(size: size * 0.36)).foregroundStyle(Color(hex: RibsColor.ink)).offset(x: size * 0.04))
            .accessibilityHidden(true)
    }
}

struct RibsTrackCard: View {
    let track: Track
    let size: CGFloat
    var detail: String?
    let onOpen: () -> Void
    @Environment(\.playingPage) private var page
    @State private var hover = false

    var body: some View {
        let on = plays(track, page)
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                FilmDisc(url: Artwork.sized(track.artworkURL ?? track.artistAvatarURL), seed: track.id, size: size, lit: hover || on)
                    .overlay { if hover { DiscPlayMark(size: size > 150 ? 46 : 38).transition(.opacity) } }
                Caption(title: track.title, detail: detail ?? track.artist, red: on, width: detail == nil ? size : size + 40)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .trackQueueMenu(track)
        .accessibilityLabel("\(track.title), \(track.artist)").accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

/// A playlist in its envelope, an album on its clip; "▶" under the pointer plays all of it, the card opens the list.
struct RibsPlaylistCard: View {
    let title: String, by: String
    let count: Int
    let art: URL?
    let seed: Int
    let album: Bool
    var locked = false
    let size: CGFloat
    let onOpen: () -> Void
    var onPlay: (() -> Void)?
    @State private var hover = false

    init(item p: PlaylistItem, size: CGFloat, onOpen: @escaping () -> Void, onPlay: (() -> Void)? = nil) {
        title = p.title; by = p.ownerName; count = p.trackCount; art = Artwork.sized(p.artworkURL); seed = p.id; album = p.isAlbum; locked = !p.isPublic
        self.size = size; self.onOpen = onOpen; self.onPlay = onPlay
    }
    init(item p: CatalogPlaylist, size: CGFloat, onOpen: @escaping () -> Void, onPlay: (() -> Void)? = nil) {
        title = p.title; by = p.subtitle; count = p.trackCount; art = Artwork.sized(p.artworkURL); seed = Int(stableHash(p.id) % 997); album = p.isAlbum
        self.size = size; self.onOpen = onOpen; self.onPlay = onPlay
    }

    private var tracks: String { count > 0 ? "\(count) \(PlaylistPage.tracksWord(count))" : "" }

    var body: some View {
        Button(action: onOpen) {
            if album {
                VStack(alignment: .leading, spacing: 14) {
                    AlbumFilms(art: art, seed: seed, size: size, lit: hover)
                    Caption(title: title, detail: [by, tracks].filter { !$0.isEmpty }.joined(separator: ", "), width: size)
                }
                .padding(.top, 10).contentShape(Rectangle())
            } else {
                PaperEnvelope(title: title, left: by, right: tracks, art: art, seed: seed, size: size, locked: locked, lit: hover).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        // Outside the card's own button (a button inside a button's label does not reliably get the click).
        .overlay(alignment: .top) {
            if hover, let onPlay {
                Button(action: onPlay) { DiscPlayMark(size: 44).contentShape(Circle()) }
                    .buttonStyle(.plain).help("Играть весь плейлист").accessibilityLabel("Играть: \(title)")
                    .offset(x: album ? 0 : size * 0.04, y: album ? size / 2 - 12 : size * 0.13 - 22 + size * 0.02)
            }
        }
        .pageHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .accessibilityElement(children: .contain).accessibilityLabel("\(album ? "Альбом" : "Плейлист"): \(title), \(by), \(tracks)")
    }
}

struct RibsArtistCard: View {
    let artist: Artist
    let size: CGFloat
    let onOpen: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                ChestFilm(art: Artwork.sized(artist.avatarURL), size: size, lit: hover)
                Caption(title: artist.name, detail: "\(Compact.format(artist.followers)) \(Self.word(artist.followers))", width: size)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { hover = $0 }
    }
    static func word(_ n: Int) -> String {
        if n >= 1000 { return "подписчиков" }
        let a = n % 100, b = n % 10
        return (11...14).contains(a) ? "подписчиков" : b == 1 ? "подписчик" : (2...4).contains(b) ? "подписчика" : "подписчиков"
    }
}

/// One track in a list: number, date or time, its record, title and artist, a value on the right.
struct RibsTrackRow: View {
    let track: Track
    var lead: String?
    var trailing: String?
    var genre: String?
    var playing = false
    var ring = false
    var leadWidth: CGFloat = 26
    var disc: CGFloat = 42
    let action: () -> Void
    @Environment(\.playingPage) private var page
    @State private var hover = false

    var body: some View {
        let on = playing || plays(track, page)
        Button(action: action) {
            HStack(spacing: 16) {
                if let lead {
                    Text(lead).font(.fira(16)).monospacedDigit().foregroundStyle(on ? Palette.defaultAccent : Palette.textPrimary)
                        .frame(minWidth: leadWidth, alignment: .trailing).lineLimit(1).fixedSize()
                }
                FilmDisc(url: Artwork.sized(track.artworkURL ?? track.artistAvatarURL, "t200x200"), seed: track.id, size: disc, lit: hover || on)
                VStack(alignment: .leading, spacing: 0) {
                    Text(track.title.isEmpty ? "Без названия" : track.title).font(.fira(16.5, bold: true)).foregroundStyle(on ? Palette.defaultAccent : Palette.textPrimary).lineLimit(1)
                    Text(track.artist).font(.fira(15)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                .background { if on && ring { DrawnRing(width: 2.4, seed: 21).padding(.horizontal, -18).padding(.vertical, -7) } }
                Spacer(minLength: 12)
                if let genre, !genre.isEmpty { Text(genre).font(.fira(16)).foregroundStyle(Palette.textMuted).lineLimit(1) }
                if let trailing { Text(trailing).font(.fira(16)).monospacedDigit().foregroundStyle(Palette.textPrimary).lineLimit(1).fixedSize() }
            }
            .frame(height: 46).padding(.horizontal, 10)
            .background(Rectangle().fill(Palette.ornament.opacity(hover ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { hover = $0 }
        .trackQueueMenu(track)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}
