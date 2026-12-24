import SwiftUI

/// History of "На рёбрах", "История болезни": one long film down the page, every play is a rib, days are its groups of ribs.
struct RibsHistory: View {
    @ObservedObject var library: LibraryModel
    let nav: NavigationModel
    let player: NowPlayingBridge
    var bottomInset: CGFloat
    @AppStorage(Season.key) private var outfit = Season.Mode.season.rawValue
    @Environment(\.playingPage) private var page

    /// One piece of the film with its words: a day's name or a play.
    enum Piece: Identifiable {
        case day(String, Int, first: Bool)
        case play(HistoryEntry, at: Int, share: Double, next: (share: Double, down: CGFloat)?, end: Bool, ring: Bool)
        var id: String { switch self { case .day(let t, _, _): return "day " + t; case .play(let e, _, _, _, _, _): return "play " + e.id } }
    }
    /// How long the rib of play `j` of `n` in one day is: a chest, narrow at both ends; a short day only grows.
    static func share(_ j: Int, of n: Int) -> Double { n < 3 ? 0.72 + 0.1 * Double(j) : 0.56 + 0.44 * sin(.pi * (Double(j) + 0.9) / (Double(n) + 0.8)) }

    static func pieces(_ days: [HistoryDays.Day], playing: (Track) -> Bool = { _ in false }) -> [Piece] {
        var out: [Piece] = [], k = 0, ringed = false
        for (d, day) in days.enumerated() {
            out.append(.day(day.title, day.entries.count, first: d == 0))
            let n = day.entries.count
            for (j, e) in day.entries.enumerated() {
                let next: (Double, CGFloat)? = j + 1 < n ? (share(j + 1, of: n), 52) : d + 1 < days.count ? (share(0, of: days[d + 1].entries.count), 52 + 68) : nil
                let on = !ringed && playing(e.track)
                if on { ringed = true }
                out.append(.play(e, at: k, share: share(j, of: n), next: next.map { (share: $0.0, down: $0.1) }, end: j == n - 1, ring: on)); k += 1
            }
        }
        return out
    }

    private static let time: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.dateFormat = "HH:mm"; return f }()

    var body: some View {
        let dressed = Season.dressed(outfit)
        RibsScroll(bottomInset: bottomInset) { W in
            let w = min(W, RibsScroll<EmptyView>.most), spine = Spine(w >= 1000 ? 300 : 190)
            let pieces = Self.pieces(HistoryDays.group(library.history)) { t in page.map { p in t.permalinkURL.map { NavigationModel.samePage($0, p) } ?? false } ?? false }
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    Vertebrae(spine: spine, at: [22, 44, 66, 88, 109]).frame(width: spine.width, height: 118, alignment: .topLeading)
                    header(w - 72 - spine.width - 32, big: w >= 1000).padding(.leading, 32)
                }
                ForEach(pieces) { row($0, spine, w - 72 - spine.width, dressed) }
                if library.history.isEmpty { empty(spine) }
                Vertebrae(spine: spine, at: [18, 40]).frame(width: spine.width, height: 58, alignment: .topLeading)
            }
            .frame(width: w - 72, alignment: .leading)
            .background(alignment: .topLeading) { SpineFilm(spine: spine) }
            .padding(.top, 6)
        }
        .onAppear { library.loadIfNeeded() }
    }

    private func header(_ w: CGFloat, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                HandText("История болезни", big ? 70 : 54).accessibilityLabel("История прослушиваний").accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                IconButton(symbol: "arrow.clockwise", accent: Palette.defaultAccent) { library.refresh() }.help("Обновить")
                IconButton(symbol: "arrow.up.right", accent: Palette.defaultAccent) { nav.open(path: "/you/history") }.help("Открыть на сайте").accessibilityLabel("Открыть на сайте")
            }
            .frame(height: 78)
            HStack(spacing: 18) {
                let n = library.history.count
                Text(n == 0 ? "Что вы слушали недавно" : "\(n) \(Plural.of(n, "последнее прослушивание", "последних прослушивания", "последних прослушиваний"))").font(.fira(16)).foregroundStyle(Palette.textSecondary)
                if library.refreshing || library.shownFrom != nil { RibsSync(refreshing: library.refreshing, shownFrom: library.shownFrom, error: library.refreshError) }
            }
            .padding(.leading, 4)
        }
        .padding(.top, 10).frame(width: w, alignment: .leading)
    }

    private func empty(_ s: Spine) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Vertebrae(spine: s, at: (0..<14).map { 13 + CGFloat($0) * 21.8 }).frame(width: s.width, height: 312, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 6) {
                HandText(library.state == .ready ? "Жалоб нет" : "Проявляю снимок…", 40)
                Text(library.state == .ready ? "История прослушиваний пуста. Включи что-нибудь, и здесь вырастет первое ребро." : "Загружаю историю…").font(.fira(16)).foregroundStyle(Palette.textSecondary)
            }
            .padding(.leading, 36).padding(.top, 40)
        }
    }

    @ViewBuilder private func row(_ p: Piece, _ s: Spine, _ w: CGFloat, _ dressed: Bool) -> some View {
        switch p {
        case .day(let title, let n, let first):
            HStack(alignment: .bottom, spacing: 0) {
                Vertebrae(spine: s, at: first ? [13, 35, 56] : [40, 61]).frame(width: s.width, height: 68, alignment: .topLeading)
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    HandText(title, 36)
                    Text("\(n)").font(.fira(16)).foregroundStyle(Palette.textMuted)
                }
                .padding(.leading, 36).padding(.bottom, 4)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            }
            .frame(height: 68)
        case .play(let e, let i, let share, let next, let end, let ring):
            HStack(spacing: 0) {
                Rib(spine: s, share: share, end: end, next: next, bulb: dressed ? i : nil).frame(width: s.width, height: 52, alignment: .topLeading)
                RibsTrackRow(track: e.track, lead: Self.time.string(from: e.playedAt), trailing: Clock.format(e.track.durationMs / 1000), genre: w > 620 ? e.track.genre : nil, ring: ring, leadWidth: 42) {
                    player.play(e.track, in: library.history.map(\.track))
                }
                .padding(.leading, 20)
            }
            .frame(height: 52)
        }
    }
}

/// Where the spine lies on a film of this width and how long the ribs get: a narrow film shows less of the left side.
struct Spine: Equatable {
    let width: CGFloat, x: CGFloat, k: CGFloat
    init(_ w: CGFloat) { width = w; x = w >= 300 ? 96 : 44; k = w >= 300 ? 1 : 0.71 }
    /// The end of a rib, from the top left corner of its row.
    func end(_ share: Double) -> CGPoint { CGPoint(x: x + 178 * k * share, y: 26 + 11.4) }
}

/// The film itself behind all the pieces.
private struct SpineFilm: View {
    let spine: Spine
    var body: some View {
        ZStack(alignment: .top) {
            if let t = RibsFilm.spineTile(width: Int(spine.width), x: spine.x / spine.width) { Image(decorative: t, scale: 1).resizable(resizingMode: .tile) } else { Color(hex: RibsColor.film) }
        }
        .frame(width: spine.width).clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .background { FilmShadow(radius: 5) }
        .overlay(alignment: .topLeading) { ForEach([0.22, 0.73], id: \.self) { FilmClip().offset(x: spine.width * $0, y: -6) } }
        .accessibilityHidden(true)
    }
}

/// Small vertebrae between the days.
private struct Vertebrae: View {
    let spine: Spine
    let at: [CGFloat]
    var body: some View {
        let p = RibsFilm.place("spine")
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(at, id: \.self) { y in FilmPicture(["spine"], look: .light).frame(width: p.width, height: p.height).offset(x: spine.x - 96 + p.minX, y: y - p.height / 2) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A play: its vertebra, both ribs and, in the New Year's days, a bulb of the garland on the end.
private struct Rib: View {
    let spine: Spine
    let share: Double
    let end: Bool
    let next: (share: Double, down: CGFloat)?
    let bulb: Int?

    var body: some View {
        let e = spine.end(share), (s, k, last) = (spine, spine.k * share, end)
        ZStack(alignment: .topLeading) {
            Color.clear
            Developed("rib \(Int(s.width)) \(Int(k * 500)) \(last)") { Self.picture(s, k, last) }.frame(width: s.width, height: Self.height)
            if let bulb {
                if let next {
                    let to = spine.end(next.share)
                    Path { p in
                        let y0 = e.y + 2, y1 = to.y + next.down + 2
                        p.move(to: CGPoint(x: e.x, y: y0))
                        p.addCurve(to: CGPoint(x: to.x, y: y1), control1: CGPoint(x: e.x - 26, y: y0 + (y1 - y0) * 0.45), control2: CGPoint(x: to.x - 26, y: y0 + (y1 - y0) * 0.6))
                    }
                    .stroke(Color(hex: 0x04101c), lineWidth: 1.7)
                }
                Bulb(index: bulb).offset(x: e.x - 24, y: e.y + 9 - 24)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension Rib {
    fileprivate static let height: CGFloat = 66
    /// The vertebra and both ribs in one picture: a row has less to lay out while the page scrolls. `k`: how much of the longest rib.
    nonisolated fileprivate static func picture(_ s: Spine, _ k: CGFloat, _ end: Bool) -> CGImage? {
        let l = end ? "row-l-end" : "row-l", r = end ? "row-r-end" : "row-r", a = RibsFilm.place(l), b = RibsFilm.place(r), h: CGFloat = 66
        guard let c = FilmRecord.context(Int(s.width * 2), Int(h * 2)), let left = RibsFilm.picture([l], .film, .light), let right = RibsFilm.picture([r], .film, .light) else { return nil }
        c.scaleBy(x: 2, y: 2); c.interpolationQuality = .high
        c.draw(left, in: CGRect(x: a.minX - 96 + s.x, y: h - (a.maxY - 14), width: a.width, height: a.height))     // a narrow film shows less of this side
        c.draw(right, in: CGRect(x: s.x + (b.minX - 96) * k, y: h - (b.maxY - 14), width: b.width * k, height: b.height))
        return c.makeImage()
    }
}

/// A bulb of the garland: the glass is a picture, its light another one over it.
struct Bulb: View {
    let index: Int
    @EnvironmentObject private var motion: MotionGate
    var body: some View {
        ZStack {
            if let i = Self.picture(index, glow: false) { Image(decorative: i, scale: 2) }
            if AppMode.stillBackdrop { if let i = Self.picture(index, glow: true) { Image(decorative: i, scale: 2) } } else { BulbLight(index: index, running: motion.running) }
        }
        .frame(width: 48, height: 48)
    }
    static func picture(_ index: Int, glow: Bool) -> CGImage? {
        let n = ((index % 3) + 3) % 3, hex = [RibsColor.pencil, RibsColor.amber, RibsColor.green][n]
        return RibsFilm.kept("bulb \(n) \(glow)") {
            guard let c = FilmRecord.context(96, 96) else { return nil }
            c.scaleBy(x: 2, y: 2); c.translateBy(x: 24, y: 24); c.scaleBy(x: 1, y: -1)
            let col = NSColor(hex: hex)
            if glow {
                let g = CGGradient(colorsSpace: RibsFilm.space, colors: [col.withAlphaComponent(0.75).cgColor, col.withAlphaComponent(0.24).cgColor, col.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 0.45, 1])!
                c.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 19, options: [])
                c.setFillColor(col.blended(withFraction: 0.25, of: .white)!.cgColor); c.fillEllipse(in: CGRect(x: -3.7, y: -5, width: 7.4, height: 10))
                c.setFillColor(NSColor.white.withAlphaComponent(0.8).cgColor); c.fillEllipse(in: CGRect(x: -2.1, y: -3.3, width: 2.2, height: 3.6))
            } else {
                c.setFillColor(NSColor(hex: 0x071220).cgColor); c.fill([CGRect(x: -2.2, y: -7.5, width: 4.4, height: 3.5)])
                c.setFillColor(col.blended(withFraction: 0.45, of: .black)!.cgColor); c.fillEllipse(in: CGRect(x: -3.7, y: -5, width: 7.4, height: 10))
            }
            return c.makeImage()
        }
    }
}
