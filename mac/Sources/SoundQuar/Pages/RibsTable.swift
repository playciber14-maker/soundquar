import AppKit
import SwiftUI

/// The top of Home in "На рёбрах": a light table with the playing track cut on an X-ray, the next tracks hanging as films
/// and the spine to seek along. The pictures are one Metal view (Design/XRay); words and buttons lie over it.
struct RibsTable: View {
    @ObservedObject var player: NowPlayingBridge
    @ObservedObject var queue: QueueModel
    let track: Track?
    let live: Bool
    let bars: [Double]
    let mix: CatalogPlaylist?
    let mixTracks: [Track]
    let loading: Bool
    let flow: () -> Void
    let openMix: () -> Void
    let refresh: () -> Void

    @State private var width: CGFloat = 1280
    @AppStorage(Season.key) private var outfit = Season.Mode.season.rawValue

    private var newYear: Bool { Season.dressed(outfit) }

    /// The next four: of the queue while it plays, otherwise of the mix.
    private var upcoming: [(key: String, track: Track, entry: Int?)] {
        if live || player.state.hasTrack, !queue.upcoming.isEmpty {
            return queue.upcoming.prefix(4).map { ("q\($0.id)", $0.track, $0.id) }
        }
        return mixTracks.filter { $0.id != track?.id }.prefix(4).map { ("m\($0.id)", $0, nil) }
    }

    private var layout: RibsLayout {
        var l = RibsLayout(width: width, tally: newYear)
        if let t = track { l.words = PencilTitle.height(t.title, size: l.titleSize, width: l.titleWidth) - 0.16 * l.titleSize + 6 * l.u + l.artistSize * 1.26 }
        return l
    }

    var body: some View {
        let l = layout, up = upcoming
        // the words lie over the table and never make it wider
        LightTable(clock: player.clock, flow: player.flow, track: track.map { "\($0.id)" } ?? "", live: live, liked: live && player.state.liked,
                       duration: (track?.durationMs ?? 0) / 1000, bars: bars,
                       next: up.map { .init(key: $0.key, title: $0.track.title, detail: "\($0.track.artist), \(Clock.format($0.track.durationMs / 1000))") },
                       newYear: newYear, words: l.words,
                       onSeek: { player.seek(to: $0) },
                       onFilm: { key in
                           guard let f = up.first(where: { $0.key == key }) else { return }
                           if let e = f.entry { player.playQueued(entry: e) } else { player.play(f.track, in: mixTracks) }
                       })
        .frame(height: l.height)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topLeading) { words(l).offset(x: l.titleX, y: l.titleY - 0.16 * l.titleSize) }   // the face has air above its letters
        .overlay(alignment: .topLeading) { actions.offset(x: l.titleX + 6 * l.u, y: l.actionsY) }
        .overlay(alignment: .topLeading) { if newYear { NewYearCount(unit: l.u).offset(x: l.tallyX, y: l.titleY + 4 * l.u) } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    @ViewBuilder private func words(_ l: RibsLayout) -> some View {
        if let t = track {
            VStack(alignment: .leading, spacing: 6 * l.u) {
                PencilTitle(text: t.title, size: l.titleSize, width: l.titleWidth, key: t.id)
                FlowSwap(player.flow, key: "\(t.id)") {
                    Text(t.artist).font(PencilTitle.hand(t.artist, l.artistSize)).foregroundStyle(Palette.ornament).lineLimit(1)
                        .frame(maxWidth: l.titleWidth, alignment: .leading).padding(.leading, 8 * l.u)
                }
            }
        } else {
            Text(loading ? "Собираю ваш поток…" : "Персональный микс SoundCloud не найден в ваших подборках.")
                .font(.sq(17)).foregroundStyle(Palette.textSecondary).frame(width: l.titleWidth, alignment: .leading).padding(.top, 20)
        }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            ActionButton(title: "Плыть по течению", symbol: "play.fill", accent: Palette.defaultAccent, action: flow)
                .disabled(mix == nil && track == nil)
            if mix != nil { ActionButton(title: "Весь микс", symbol: "list.bullet", filled: false, accent: Palette.defaultAccent, action: openMix) }
            IconButton(symbol: "arrow.clockwise", accent: Palette.defaultAccent, action: refresh).help("Обновить")
        }
        .fixedSize()
    }
}

/// A track title written on the film with a red grease pencil. Long titles get smaller, then break into two lines; letters the
/// handwriting does not have put the whole title into the theme's plain face.
struct PencilTitle: View {
    let text: String
    let size: CGFloat, width: CGFloat
    let key: Int
    @State private var written: CGFloat = 1
    /// The title of the track before, rubbed out while the new one is written.
    @State private var gone: Shown?
    @State private var left = 0.0

    private struct Shown: Equatable { let text: String, key: Int }
    struct Fit: Equatable { var font: String, size: CGFloat, lines: [String], width: CGFloat }

    private static var faces: [String: NSFont] = [:]
    static func hasLetters(_ s: String, _ font: String) -> Bool {
        guard let f = faces[font] ?? NSFont(name: font, size: 12) else { return false }
        faces[font] = f
        let u = Array(s.utf16)
        var g = [CGGlyph](repeating: 0, count: u.count)
        CTFontGetGlyphsForCharacters(f, u, &g, u.count)
        // the second half of a pair (an emoji) has no glyph of its own even when the first has one
        return zip(u, g).allSatisfy { UTF16.isTrailSurrogate($0) || $1 != 0 }
    }
    static func hand(_ s: String, _ size: CGFloat) -> Font {
        hasLetters(s, "Marck Script") ? .custom("Marck Script", size: size) : .custom("Fira Sans Condensed", size: size * 0.8)
    }
    static func measure(_ s: String, _ font: String, _ size: CGFloat) -> CGFloat {
        guard let f = NSFont(name: font, size: size) else { return CGFloat(s.count) * size * 0.5 }
        return (s as NSString).size(withAttributes: [.font: f, .kern: -0.02 * size]).width
    }

    static func fit(_ raw: String, size: CGFloat, width: CGFloat) -> Fit {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hand = hasLetters(s, "Marck Script"), font = hand ? "Marck Script" : "FiraSansCondensed-SemiBold", full = hand ? size : size * 0.66
        let one = measure(s, font, full)
        if one <= width { return Fit(font: font, size: full, lines: [s], width: one) }
        if width / one >= 0.68 { return Fit(font: font, size: full * width / one, lines: [s], width: width) }
        // two lines, broken where the longer one is shortest
        let words = s.split(separator: " ").map(String.init), half = full * 0.64
        var best = [s], most = one
        for i in words.indices.dropFirst() {
            let a = words[..<i].joined(separator: " "), b = words[i...].joined(separator: " ")
            let w = max(measure(a, font, full), measure(b, font, full))
            if w < most { most = w; best = [a, b] }
        }
        let z = min(half, max(full * 0.36, full * width / most))
        return Fit(font: font, size: z, lines: best, width: min(width, most * z / full))
    }

    /// The height of the whole drawing below, pencil line included.
    static func height(_ text: String, size: CGFloat, width: CGFloat) -> CGFloat {
        let f = fit(text, size: size, width: width), n = CGFloat(f.lines.count)
        let line = NSFont(name: f.font, size: f.size).map { $0.ascender - $0.descender + $0.leading } ?? f.size * 1.2
        return n * line - (n - 1) * f.size * 0.3 + 10 + (n > 1 ? 2 : -f.size * 0.13)
    }

    private func drawing(_ text: String, _ key: Int) -> some View {
        let f = Self.fit(text, size: size, width: width)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: -f.size * 0.3) {
                ForEach(Array(f.lines.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.custom(f.font, size: f.size)).kerning(-0.02 * f.size).lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(maxWidth: width + 14, alignment: .leading)
            PencilLine(width: 5 * size / 92, wobble: 2, seed: UInt64(abs(key % 97) + 3)).fill(Palette.defaultAccent)
                .frame(width: max(60, f.width * 0.86), height: 10)
                .padding(.leading, 6).padding(.top, f.lines.count > 1 ? 2 : -f.size * 0.13)
        }
        .foregroundStyle(Palette.defaultAccent)
        .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        drawing(text, key)
        .mask(alignment: .leading) { Rectangle().scale(x: written, anchor: .leading).padding(.vertical, -20).padding(.horizontal, -12) }
        .overlay(alignment: .topLeading) { if let gone { drawing(gone.text, gone.key).opacity(left).allowsHitTesting(false) } }
        .help(text)
        .accessibilityElement(children: .ignore).accessibilityLabel(text)
        .onChange(of: Shown(text: text, key: key)) { was, now in
            guard was.key != now.key, MotionGate.current?.running ?? false else { return }
            gone = was; left = 1
            withAnimation(.easeOut(duration: 0.28)) { left = 0 } completion: { if left == 0 { gone = nil } }
            written = 0
            withAnimation(.timingCurve(0.77, 0, 0.175, 1, duration: 0.62)) { written = 1 }
        }
    }
}

/// "До Нового года" with a pencil stroke for every day left, the fifth across the four before it.
struct NewYearCount: View {
    let unit: CGFloat

    var body: some View {
        let days = Season.daysLeft(AppMode.now), z = max(0.72, unit)
        VStack(alignment: .leading, spacing: 8 * z) {
            Text(days == nil ? "С Новым годом!" : "До Нового года").font(.custom("Marck Script", size: 30 * z))
            if let days {
                if days <= 31 { Tally(count: days, unit: z).frame(width: 204 * z, height: CGFloat((days + 14) / 15) * 44 * z) }
                else { Text("\(days) \(Plural.days(days))").font(.custom("Marck Script", size: 30 * z)) }
            }
        }
        .foregroundStyle(Palette.ornament)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(days.map { "До Нового года \($0) \(Plural.days($0))" } ?? "С Новым годом!")
    }
}

enum Plural {
    static func of(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let a = n % 100, b = n % 10
        return (11...14).contains(a) ? many : b == 1 ? one : (2...4).contains(b) ? few : many
    }
    static func days(_ n: Int) -> String { of(n, "день", "дня", "дней") }
    static func plays(_ n: Int) -> String { of(n, "прослушивание", "прослушивания", "прослушиваний") }
    /// How long ago, in words: "сейчас", "5 часов", "вчера", "3 дня", "неделя", "2 недели", "месяц".
    static func ago(_ date: Date?, _ now: Date) -> String {
        guard let date else { return "" }
        let h = Int(max(0, now.timeIntervalSince(date)) / 3600), d = h / 24
        if h < 1 { return "сейчас" }
        if d < 1 { return "\(h) \(of(h, "час", "часа", "часов"))" }
        if d == 1 { return "вчера" }
        if d < 7 { return "\(d) \(days(d))" }
        if d < 30 { return d < 14 ? "неделя" : "\(d / 7) \(of(d / 7, "неделя", "недели", "недель"))" }
        return d < 60 ? "месяц" : "\(d / 30) \(of(d / 30, "месяц", "месяца", "месяцев"))"
    }
}

struct Tally: View {
    let count: Int, unit: CGFloat
    var body: some View {
        Canvas { ctx, _ in
            for i in 0..<count {
                let g = i / 5, k = i % 5, x = CGFloat(g % 3) * 68, y = CGFloat(g / 3) * 44
                let j = CGFloat((i * 7 + 3) % 5) - 2, a: CGPoint, b: CGPoint
                if k < 4 { a = CGPoint(x: x + 12 + CGFloat(k) * 13, y: y + 2 + j * 0.7); b = CGPoint(x: x + 10 + CGFloat(k) * 13, y: y + 32 - j * 0.6) }
                else { a = CGPoint(x: x + 2, y: y + 26); b = CGPoint(x: x + 60, y: y + 8) }
                let line = PencilLine(from: CGPoint(x: a.x, y: a.y), to: CGPoint(x: b.x, y: b.y), width: 3.4, wobble: 0.5, seed: UInt64(i + 2))
                ctx.fill(line.path(in: CGRect(x: 0, y: 0, width: 1, height: 1)).applying(CGAffineTransform(scaleX: unit, y: unit)), with: .color(Palette.ornament))
            }
        }
    }
}
