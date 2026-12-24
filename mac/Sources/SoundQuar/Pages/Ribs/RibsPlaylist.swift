import AppKit
import Combine
import SwiftUI

/// Playlist page of "На рёбрах": the paper envelope with its record on the left, the tracks on the right, each with a bone as long as it lasts.
struct RibsPlaylist: View {
    @ObservedObject var model: PlaylistModel
    let nav: NavigationModel
    let player: NowPlayingBridge
    var bottomInset: CGFloat
    let backTitle: String
    let playRow: (Track) -> Void
    let playAll: () -> Void
    @Environment(\.playingPage) private var page
    @EnvironmentObject private var motion: MotionGate

    private func plays(_ t: Track) -> Bool { page.map { p in t.permalinkURL.map { NavigationModel.samePage($0, p) } ?? false } ?? false }

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, RibsScroll<EmptyView>.most), on = model.tracks.contains(where: plays)
            if w >= 1060 {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            back.padding(.leading, 14).frame(height: 38)
                            envelope(1, on).padding(.leading, 40)
                            buttons.padding(.leading, 40).padding(.top, 30)
                        }
                        .padding(.top, 12).padding(.bottom, 30 + bottomInset)
                    }
                    .frame(width: 474)
                    list(w - 474 - 36, top: 36)
                }
                .frame(width: w).frame(maxWidth: .infinity)
            } else {
                list(w - 72, top: 14, header: AnyView(narrow(w - 72, on))).frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: The envelope

    private var back: some View { RibsBack(title: backTitle) { nav.closePlaylist() }.help("Назад: \(backTitle)") }

    private var fields: [(String, String)] {
        guard let r = model.ref else { return [] }
        var f: [(String, String)] = []
        if !r.subtitle.isEmpty { f.append((r.kind == .playlist || r.kind == .album ? "Автор" : "О чём", r.subtitle)) }
        f.append(("Внутри", "\(model.totalCount) \(PlaylistPage.tracksWord(model.totalCount))"))
        if model.durationMs > 0 { f.append(("Время", PlaylistParse.durationText(model.durationMs))) }
        if model.likes > 0 { f.append(("Нравится", Compact.format(model.likes))) }
        return f
    }

    private func envelope(_ k: CGFloat, _ playing: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            PlaylistRecord(url: Artwork.sized(model.ref?.artworkURL ?? model.tracks.first?.artworkURL, "t500x500"), seed: Int(stableHash(model.ref?.id ?? "") % 997), size: 336, lit: playing, clock: player.clock).id(model.ref?.id)
                .background { DiscShadow().frame(width: 400, height: 400) }
                .offset(x: 48, y: playing ? 0 : 26)
                .animation(motion.running ? .timingCurve(0.77, 0, 0.175, 1, duration: 0.55) : nil, value: playing)
            paper.frame(width: 400, height: 348, alignment: .topLeading).rotationEffect(.degrees(-1.2)).offset(y: 138)
        }
        .frame(width: 400, height: 486, alignment: .topLeading)
        .scaleEffect(k, anchor: .topLeading).frame(width: 400 * k, height: 486 * k, alignment: .topLeading)
    }

    private var paper: some View {
        let title = model.ref?.title.isEmpty == false ? model.ref!.title : "Без названия", ink = Color(hex: RibsColor.ink)
        let fit = PencilTitle.fit(title, size: 62, width: 344)
        return ZStack(alignment: .topLeading) {
            if let p = Paper.picture(400, 348, notch: (140, 280, 43), lines: [198, 240, 282, 324], inset: 28) { Image(decorative: p, scale: 2).offset(x: -Paper.pad, y: -Paper.pad) }
            Text(model.ref?.kindTitle ?? "Плейлист").font(.fira(15)).foregroundStyle(ink).offset(x: 28, y: 26)
            VStack(alignment: .leading, spacing: -fit.size * 0.3) {
                ForEach(Array(fit.lines.enumerated()), id: \.offset) { _, l in Text(l).font(.custom(fit.font, size: fit.size)).lineLimit(1).minimumScaleFactor(0.6) }
            }
            // two lines stand higher: the pencil line goes under both
            .foregroundStyle(Color(hex: 0xb8190f)).frame(width: 346, height: 92, alignment: .bottomLeading).offset(x: 28, y: fit.lines.count > 1 ? 44 : 58)
            .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityAddTraits(.isHeader)
            Self.underline(max(80, fit.width * 0.78)).fill(Color(hex: RibsColor.pencil)).accessibilityHidden(true)
            ForEach(Array(fields.enumerated()), id: \.offset) { i, f in
                field(f.0, f.1).foregroundStyle(ink).offset(x: 28, y: 163 + CGFloat(i) * 42)
            }
        }
    }
    private func field(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(name).font(.fira(15)).frame(width: 104, alignment: .leading)
            HandText(value, 28)
            Spacer(minLength: 0)
        }
        .frame(width: 344, height: 36, alignment: .bottomLeading).accessibilityElement(children: .combine)
    }
    private static func underline(_ w: CGFloat) -> Path {
        let p: [CGPoint] = (0..<12).map { i in
            let t = CGFloat(i)
            return CGPoint(x: 32 + t * w / 11, y: 143 + sin(t * 0.9) * 1.8 - t * 0.4)
        }
        return Wax.path(p, width: 3.6, seed: 4)
    }

    private var buttons: some View {
        HStack(spacing: 4) {
            ActionButton(title: "Играть", symbol: "play.fill", accent: Palette.defaultAccent) { playAll() }
            ActionButton(title: "Открыть на сайте", symbol: "arrow.up.right", filled: false, accent: Palette.defaultAccent) { nav.openURL(model.ref?.permalinkURL) }
        }
        .disabled(model.ref?.permalinkURL == nil)
    }

    private func narrow(_ w: CGFloat, _ on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            back.padding(.leading, -12)
            HStack(alignment: .bottom, spacing: 30) {
                envelope(0.74, on)
                VStack(alignment: .leading, spacing: 4) {
                    ActionButton(title: "Играть", symbol: "play.fill", accent: Palette.defaultAccent) { playAll() }
                    ActionButton(title: "Открыть на сайте", symbol: "arrow.up.right", filled: false, accent: Palette.defaultAccent) { nav.openURL(model.ref?.permalinkURL) }.padding(.leading, -22)
                }
                .disabled(model.ref?.permalinkURL == nil).padding(.bottom, 10)
            }
        }
        .padding(.bottom, 20)
    }

    // MARK: Tracks

    private func list(_ w: CGFloat, top: CGFloat, header: AnyView? = nil) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("top")
                    if let header { header }
                    if let ref = model.ref { content(ref, w) }
                }
                .frame(width: w, alignment: .leading).padding(.horizontal, header == nil ? 0 : 36).padding(.trailing, header == nil ? 36 : 0)
                .padding(.top, top).padding(.bottom, 30 + bottomInset)
            }
            .onChange(of: model.openTick) { _, _ in proxy.scrollTo("top", anchor: .top) }
        }
    }

    @ViewBuilder private func content(_ ref: PlaylistRef, _ w: CGFloat) -> some View {
        switch model.state {
        case .idle, .loading: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Загружаю треки…").font(.fira(16)) }.foregroundStyle(Palette.textSecondary).padding(.top, 14)
        case .failed(let m):
            VStack(alignment: .leading, spacing: 10) {
                Text(m).font(.fira(16)).foregroundStyle(Palette.defaultAccent)
                ActionButton(title: "Повторить", symbol: "arrow.clockwise", filled: false, accent: Palette.defaultAccent) { model.open(ref) }.padding(.leading, -22)
            }
            .padding(.top, 14)
        case .ready:
            let shown = model.shown, bone = min(250, max(96, (w - 60) * 0.31)), most = shown.map(\.durationMs).max() ?? 1, hours = most >= 3_600_000
            HStack(spacing: 14) {
                finder.frame(width: min(420, w * 0.56))
                if !shown.isEmpty { SmallPrint("Чем длиннее кость, тем длиннее трек").lineLimit(1) }
            }
            .padding(.leading, 4).padding(.bottom, 24)
            if !model.query.isEmpty && shown.isEmpty {
                if model.isComplete {
                    HStack(spacing: 22) { FishFilm(width: 220); HandText("Здесь такого нет", 34) }.padding(.top, 10)
                } else { Text("Пока не нашлось, догружаю остальные треки…").font(.fira(16)).foregroundStyle(Palette.textMuted) }
            }
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, t in
                BoneRow(track: t, number: number(of: t, fallback: i), bone: bone, share: max(1, t.durationMs) / max(1, most), clock: player.clock, plain: w < 620, hours: hours) { playRow(t) }
            }
            if !model.isComplete {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Загружено \(model.tracks.count) из \(model.totalCount)").font(.fira(16)).foregroundStyle(Palette.textMuted) }.padding(.top, 12)
            }
        }
    }

    /// The track's place in the whole playlist (also while the list is filtered).
    private func number(of t: Track, fallback i: Int) -> Int { model.query.isEmpty ? i + 1 : (model.tracks.firstIndex { $0.id == t.id } ?? i) + 1 }

    private var finder: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(Palette.textSecondary)
            TextField("", text: $model.query, prompt: Text("Найти в плейлисте").font(.fira(16)).foregroundColor(Palette.textMuted)).textFieldStyle(.plain).font(.fira(16)).foregroundStyle(Palette.textPrimary)
                .accessibilityLabel("Найти в плейлисте")
            if !model.query.isEmpty {
                Text("\(model.shown.count)").font(.fira(16)).foregroundStyle(Palette.textMuted)
                Button { model.query = "" } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 34).contentShape(Rectangle()) }.buttonStyle(.plain).help("Очистить")
            }
        }
        .padding(.leading, 18).padding(.trailing, 8).frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: RibsColor.well)))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color(hex: RibsColor.railEdge), lineWidth: 1))
    }
}

/// The shadow of the big record: it does not turn with it.
private struct DiscShadow: View {
    var body: some View {
        Developed("disc shadow") {
            guard let c = FilmRecord.context(400, 400) else { return nil }
            c.setShadow(offset: CGSize(width: 0, height: -5), blur: 9, color: NSColor(hex: RibsColor.ink).withAlphaComponent(0.3).cgColor)
            c.setFillColor(NSColor(hex: RibsColor.film).cgColor); c.fillEllipse(in: CGRect(x: 38, y: 38, width: 324, height: 324))
            c.setShadow(offset: .zero, blur: 0, color: nil); c.setBlendMode(.clear); c.fillEllipse(in: CGRect(x: 180, y: 180, width: 40, height: 40))
            return c.makeImage()
        }
    }
}

/// A track of the playlist: its number by hand, the record, the bone as long as it lasts. The played part of the bone is red.
private struct BoneRow: View {
    let track: Track
    let number: Int
    let bone: CGFloat
    let share: Double
    let clock: PlaybackClock
    /// Too narrow for the number of plays.
    let plain: Bool
    /// Some track here lasts an hour or more: all times get the room for it, so that the bones start in one line.
    let hours: Bool
    let action: () -> Void
    @Environment(\.playingPage) private var page
    @State private var hover = false

    var body: some View {
        let on = page.map { p in track.permalinkURL.map { NavigationModel.samePage($0, p) } ?? false } ?? false, width = max(60, bone * CGFloat(share))
        Button(action: action) {
            HStack(spacing: 16) {
                HandText("\(number)", 26, color: on ? Palette.defaultAccent : Palette.ornament).frame(width: 38, alignment: .trailing)
                FilmDisc(url: Artwork.sized(track.artworkURL ?? track.artistAvatarURL, "t200x200"), seed: track.id, size: 42, lit: hover || on)
                VStack(alignment: .leading, spacing: 0) {
                    Text(track.title.isEmpty ? "Без названия" : track.title).font(.fira(16.5, bold: true)).foregroundStyle(on ? Palette.defaultAccent : Palette.textPrimary).lineLimit(1)
                    Text(track.artist).font(.fira(15)).foregroundStyle(Palette.textSecondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                BoneStrip(height: 26).frame(width: width).overlay { if on { PlayedBone(clock: clock).frame(width: width, height: 42) } }.frame(width: bone, alignment: .leading)
                if !plain { Text(track.playbackCount > 0 ? Compact.format(track.playbackCount) : "").font(.fira(16)).foregroundStyle(Palette.textMuted).frame(width: 70, alignment: .trailing).lineLimit(1).help("Прослушиваний") }
                Text(Clock.format(track.durationMs / 1000)).font(.fira(16)).monospacedDigit().foregroundStyle(Palette.textPrimary).frame(width: hours ? 62 : 40, alignment: .trailing)
            }
            .frame(height: 54)
            .background(Rectangle().fill(Palette.ornament.opacity(hover ? 0.07 : 0)).padding(.vertical, 2).padding(.trailing, -8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { hover = $0 }
        .trackQueueMenu(track)
        .accessibilityLabel("\(number). \(track.title), \(track.artist), \(Clock.format(track.durationMs / 1000))").accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

/// The red part of the playing track's bone with a pencil mark. It follows the clock by itself: nothing around it is laid out again.
struct PlayedBone: NSViewRepresentable {
    let clock: PlaybackClock
    func makeNSView(context: Context) -> Strip { let v = Strip(); v.bind(clock); return v }
    func updateNSView(_ v: Strip, context: Context) {}

    final class Strip: NSView {
        private var share = 0.0, drawn: CGFloat = -1
        private var sub: AnyCancellable?
        init() { super.init(frame: .zero); wantsLayer = true; layerContentsRedrawPolicy = .onSetNeedsDisplay }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override var wantsDefaultClipping: Bool { false }
        func bind(_ clock: PlaybackClock) {
            sub = clock.$position.combineLatest(clock.$duration).sink { [weak self] p, d in
                guard let self else { return }
                self.share = d > 0 ? min(1, max(0, p / d)) : 0
                if abs(self.x - self.drawn) >= 0.5 { self.needsDisplay = true }
            }
        }
        private var x: CGFloat { bounds.width * CGFloat(share) }
        override func draw(_ dirtyRect: NSRect) {
            drawn = x
            guard let c = NSGraphicsContext.current?.cgContext, let red = RibsFilm.picture(["strip"], .red) else { return }
            let h: CGFloat = 26, y = (bounds.height - h) / 2, r = CGRect(x: 0, y: y, width: bounds.width, height: h), cap = h * 1.05, px = CGFloat(red.height) / h
            c.saveGState()
            c.clip(to: CGRect(x: 0, y: y, width: x, height: h))
            c.addPath(CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)); c.clip()
            // both ends keep their shape, the shaft between them is stretched
            let W = CGFloat(red.width), cp = (cap * px).rounded()
            for (from, to) in [(CGRect(x: 0, y: 0, width: cp, height: CGFloat(red.height)), CGRect(x: 0, y: y, width: cap, height: h)),
                               (CGRect(x: cp, y: 0, width: W - cp * 2, height: CGFloat(red.height)), CGRect(x: cap, y: y, width: bounds.width - cap * 2, height: h)),
                               (CGRect(x: W - cp, y: 0, width: cp, height: CGFloat(red.height)), CGRect(x: bounds.width - cap, y: y, width: cap, height: h))] {
                guard let part = red.cropping(to: from) else { continue }
                c.saveGState(); c.translateBy(x: to.minX, y: to.maxY); c.scaleBy(x: 1, y: -1); c.draw(part, in: CGRect(origin: .zero, size: to.size)); c.restoreGState()
            }
            c.restoreGState()
            c.setFillColor(NSColor(hex: RibsColor.pencil).cgColor)
            let at = min(bounds.width - 2, max(2, x))
            c.addPath(Wax.curve(CGPoint(x: at, y: 1), CGPoint(x: at, y: bounds.height - 1), bend: 1, width: 3.2, seed: 4).cgPath); c.fillPath()
        }
    }
}
