import AppKit
import SwiftUI

/// The big "Сейчас играет" screen (0.15.0): time, the tape, colours, the change of track, the hand, the keys, opening and closing.
extension SelfTest {
    @MainActor static func nowCheck() {
        let was = AppMode.preview, preset = SQDesign.preset
        AppMode.preview = true
        defer { AppMode.preview = was; SQDesign.preset = preset }
        PreviewRenderer.motion.level = .full
        tapeClockCheck()
        tapeMapCheck()
        tapeWordsCheck()
        coverLookCheck()
        tapeViewCheck()
        nowScreenCheck()
    }

    private static func near(_ a: Double, _ b: Double, _ e: Double = 0.001) -> Bool { abs(a - b) <= e }

    private static func tapeClockCheck() {
        var c = TapeClock()
        c.restart(10, playing: true, 100)
        c.report(10, playing: true, 100)
        check(near(c.value(100.4), 10.4), "tape clock: goes on between two reports")
        check(near(c.value(100.9), 10.9) && near(c.value(103), 10.9), "tape clock: without news it stops")
        // reports twice a second, each up to 0.08 s off: the tape never goes back and stays within a tenth of a second
        var k = TapeClock(), last = 0.0, back = 0.0, off = 0.0
        k.restart(0, playing: true, 0); k.report(0, playing: true, 0)
        for i in 1...600 {
            let now = Double(i) / 60
            if i % 30 == 0 { let j = k.report(now + 0.08 * sin(Double(i) * 1.7), playing: true, now); if j { back = 9 } }
            let v = k.value(now)
            back = max(back, last - v); off = max(off, abs(v - now)); last = v
        }
        check(back <= 0.0005 && off < 0.1, "tape clock: reports a little off do not shake it (back \(back), off \(off))")
        check(c.report(40, playing: true, 101) && near(c.value(101), 40), "tape clock: a far report is a jump")
        check(near(c.value(101.3), 40.3) && near(c.value(102), 40.35), "tape clock: after a jump it waits for the sound to load")
        c.hold(60, 102)
        check(near(c.value(102.2), 60) && !c.report(40.6, playing: true, 102.2) && near(c.value(102.3), 60), "tape clock: a chosen second stands though the player still tells the old one")
        check(!c.report(60, playing: true, 102.4) && near(c.value(102.5), 60.1), "tape clock: it goes on from the chosen second")
        c.report(60.5, playing: false, 102.9)
        check(near(c.value(110), 60.5, 0.01), "tape clock: a pause stands still")
    }

    /// Lines far apart, too close for their height, and several at the same second.
    private static let dense: [LyricLine] = [(4.0, "one"), (5.0, "two"), (5.3, "three is a little longer than the others, so it takes two rows of the tape"), (5.9, "four"), (6.1, "five"), (30, "six"), (33, "seven")]
        .map { LyricLine(t: $0.0, text: $0.1) }

    private static func tapeMapCheck() {
        let w = TapeWords(dense, font: 25, width: 400, duration: 60), m = w.map
        for u in [0, 0.3, 1.0] {
            let e = m.eased(u)
            var ok = true, last = -Double.infinity
            for i in 0...6000 { let s = Double(i) / 100, y = e.y(at: s); if y <= last || !near(e.t(at: y), s, 1e-6) { ok = false }; last = y }
            check(ok, "tape: every second has its own place, there and back (\(u))")
        }
        check(w.lines.indices.dropLast().allSatisfy { w.top($0 + 1, m) - w.top($0, m) >= Double(w.lines[$0].size.height) + 9.9 }, "tape: lines never lie on each other")
        check(w.lines.allSatisfy { near(m.y(at: $0.t), w.top(w.line(at: $0.t), m) + Double(w.above), 1e-6) }, "tape: a line's first row is at its second")
        check(m.eased(0).y(at: 20) == TapeMap.plain.y(at: 20), "tape: words come from where the sound alone stood")
        check(TapeMap(rows: []).y(at: 10) == 240 && TapeMap(rows: [(0, 30), (0, 30)]).t.count == 1, "tape: no lines, or two at once, break nothing")
    }

    private static func tapeWordsCheck() {
        let w = TapeWords(dense, font: 25, width: 400, duration: 60)
        check(w.lines[2].rows.count > 1 && w.lines[0].rows.count == 1 && w.lines.allSatisfy { $0.size.width <= 400 }, "words: a long line takes more rows and stays inside")
        check(w.line(at: 3.9) == -1 && w.line(at: 4) == 0 && w.line(at: 5.95) == 3 && w.line(at: 99) == 6, "words: which line is sung")
        check(w.empty(at: 15) > 0.99 && w.empty(at: 5) == 0 && w.empty(at: 31) == 0 && w.empty(at: 50) > 0.99, "words: the sound takes the place where nobody sings, not beside words")
        let odd = TapeWords([LyricLine(t: 1, text: ""), LyricLine(t: 2, text: String(repeating: "あ", count: 300)), LyricLine(t: 9, text: "слово-с-дефисами и 🖤")], font: 21, width: 120, duration: 20)
        check(odd.lines.count == 3 && odd.lines[1].rows.count == 12 && odd.lines[1].size.width <= 120, "words: an empty line, 300 letters without a space, emoji")
        check(TapeWords([], font: 21, width: 200, duration: 100).empty(at: 50) > 0.99, "words: none at all")
        for (s, narrow) in [(CGSize(width: 860, height: 560), true), (CGSize(width: 1180, height: 780), false), (CGSize(width: 1440, height: 900), false), (CGSize(width: 2560, height: 1440), false), (CGSize(width: 1000, height: 1300), false)] {
            let l = TapeLayout(s)
            check(l.narrow == narrow && s.height - l.cover >= 190 && l.cover <= s.width / 2 && l.textX + l.textWidth <= s.width - 44 && l.textWidth > 250, "big screen: everything has room in \(s)")
        }
    }

    @MainActor private static func coverLookCheck() {
        func flat(_ c: UInt32) -> CGImage {
            let x = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            x.setFillColor(RGB(hex: c).ns.cgColor); x.fill(CGRect(x: 0, y: 0, width: 64, height: 64)); return x.makeImage()!
        }
        var pictures: [(String, CGImage)] = [0x000000, 0xffffff, 0x2c2c2c, 0x808080, 0xffff00, 0x0000ff, 0x00ff00, 0x1a0005, 0xffe9f0, 0xff5500].map { (String($0, radix: 16), flat($0)) }
        for i in 0..<12 { if let u = PreviewFixtures.track(i).artworkURL, let p = PreviewFixtures.cover(u).cgImage(forProposedRect: nil, context: nil, hints: nil) { pictures.append(("made-up \(i)", p)) } }
        check(pictures.count == 22, "cover colours: the pictures are there (\(pictures.count))")
        for preset in [DesignPreset.black, .white, .gray] {
            SQDesign.preset = preset
            let ground = RGB(hex: SQDesign.tokens.contentTop), ink = RGB(hex: SQDesign.tokens.textPrimary), bar = TapeView.barColour(preset)
            for (name, p) in pictures {
                guard let l = CoverLook(p, ground: ground, ink: ink, bar: bar) else { check(false, "cover colours: \(name)"); continue }
                check(l.accent.contrast(ground) >= 4.5 && l.on.contrast(l.accent) >= 4.5, "cover colours: readable on \(preset.rawValue), \(name): \(l.accent.contrast(ground)), \(l.on.contrast(l.accent))")
                // the played sound is seen on the theme's ground whatever the picture is
                let f = NSBitmapImageRep(cgImage: l.fringe); var least = 99.0, nearest = 9.0
                for x in stride(from: 5, to: f.pixelsWide, by: 45) { for y in stride(from: 5, to: f.pixelsHigh, by: 45) { if let c = f.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) { let q = RGB(c.redComponent, c.greenComponent, c.blueComponent); least = min(least, q.contrast(ground)); nearest = min(nearest, q.away(bar)) } } }
                check(least >= 1.55, "cover colours: played sound seen on \(preset.rawValue), \(name): \(least)")
                check(nearest >= 0.24, "cover colours: played sound is not like the sound to come on \(preset.rawValue), \(name): \(nearest)")
                check(CoverLook(p, ground: ground, ink: ink, bar: bar, known: RGB(1, 0, 0))?.accent == RGB(1, 0, 0), "cover colours: a sharper copy keeps the colour")
            }
        }
        // the picture is turned over at its right edge
        let half = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        half.setFillColor(RGB(1, 0.2, 0.2).ns.cgColor); half.fill(CGRect(x: 0, y: 0, width: 50, height: 100)); half.setFillColor(RGB(0.2, 1, 0.2).ns.cgColor); half.fill(CGRect(x: 50, y: 0, width: 50, height: 100))
        let turned = CoverLook(half.makeImage()!, ground: RGB(0, 0, 0), ink: RGB(1, 1, 1), bar: RGB(0.29, 0.29, 0.29)).map { NSBitmapImageRep(cgImage: $0.fringe) }, first = turned?.colorAt(x: 20, y: 50)
        check((first?.greenComponent ?? 0) > 0.8 && (first?.redComponent ?? 1) < 0.5, "cover colours: the sound continues the cover's right edge")
    }

    // MARK: The view, with a clock of its own

    @MainActor private static func tapeViewCheck() {
        SQDesign.preset = .black
        var now = 1000.0
        let screen = NowScreen(lyrics: LyricsModel(load: { nil }, save: { _ in })), player = NowPlayingBridge()
        screen.attach(player: player)
        let v = TapeView(screen, time: { now })
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 1180, height: 780), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = v; v.layoutSubtreeIfNeeded()
        var sought: [Double] = []
        v.onSeek = { sought.append($0) }
        func song(_ i: Int) -> NowSong { let s = NowSong(entry: i, track: PreviewFixtures.track(i), duration: 200); s.load(waveform: { _ in nil }); pump(3) { s.look != nil && s.samples != nil }; return s }
        func run(_ seconds: Double) { let end = now + seconds; while now < end { now += 1.0 / 60; v.step(now) } }
        let a = song(0), b = song(1), c = song(2)
        check(a.look != nil && a.samples?.count == 1800, "tape view: cover and the whole wave are there")

        v.show(a, direction: 0)
        v.report(40, playing: true); run(0.2)
        check(v.state.y < 40.2 * 30 - 20, "tape view: a jump is a movement, not a cut")
        run(0.7); v.report(40.9, playing: true); run(0.2)
        check(v.face?.song === a && !v.state.change && near(v.state.shown, 41.1, 0.03), "tape view: the first track at once, the numbers go on (\(v.state.shown))")
        check(near(v.state.y, 41.1 * 30, 1.5), "tape view: the sound of this moment is at the needle (\(v.state.y))")

        // the next track: old and new roll together, then only the new one is left
        v.show(b, direction: 1)
        check(v.state.waiting && v.state.shown < 0.5, "tape view: the numbers begin anew at once")
        run(0.1)
        check(v.state.change && v.face?.song === b && v.state.covers == 2, "tape view: the change has begun")
        v.show(b, direction: 1); run(0.05)
        v.show(c, direction: 1); run(0.1)
        check(v.state.change && v.face?.song === c && v.state.covers == 2, "tape view: \"Next\" twice: straight to the last one")
        run(TapeView.roll + 0.1)
        check(!v.state.change && v.state.covers == 1 && v.face?.song === c, "tape view: the change is over, one cover is left")
        let bare = NowSong(entry: 9, track: PreviewFixtures.track(3), duration: 200)       // its cover never comes
        v.show(bare, direction: -1); run(0.4)
        check(v.state.waiting && v.face?.song === c, "tape view: waits for the cover a little")
        run(0.4)
        check(!v.state.waiting && v.face?.song === bare, "tape view: does not wait for ever")
        run(1); v.show(a, direction: 0); run(0.1)
        check(!v.state.change && v.face?.song === a, "tape view: at once when asked so")

        // the hand on the tape
        v.report(40, playing: false); run(1.5)
        let x = v.plan.cover + 40, n = v.plan.needle
        v.press(CGPoint(x: x, y: n + 90)); v.release(CGPoint(x: x, y: n + 90))
        check(near(sought.last ?? 0, 43, 0.05), "tape: a press goes to that place (\(sought.last ?? 0))")
        run(0.05); let mid = v.state.y
        check(mid > 40 * 30 && mid < 43 * 30, "tape: it slides there (\(mid))")
        run(0.8); check(near(v.state.y, 43 * 30, 1), "tape: and is there")
        v.report(43, playing: false); sought = []
        v.press(CGPoint(x: x, y: n)); v.pull(CGPoint(x: x, y: n - 2)); v.pull(CGPoint(x: x, y: n - 150))
        check(near(v.state.shown, 48, 0.05) && sought.isEmpty, "tape: dragged up, later seconds come; nothing is sought yet (\(v.state.shown))")
        v.pull(CGPoint(x: x, y: n + 9000)); check(v.state.shown == 0, "tape: not before the beginning")
        v.pull(CGPoint(x: x, y: n - 90_000)); check(v.state.shown <= 200, "tape: not behind the end")
        v.pull(CGPoint(x: x, y: n - 300)); v.release(CGPoint(x: x, y: n - 300))
        check(sought.count == 1 && near(sought[0], 53, 0.05), "tape: let go, one seek (\(sought))")
        v.report(53, playing: false); run(0.5)
        v.look(200); check(near(v.state.y, 53 * 30 + 200, 1), "tape: the wheel looks ahead")
        run(2); check(near(v.state.y, 53 * 30 + 200, 1) && near(v.state.shown, 53, 0.02), "tape: the sound does not move meanwhile")
        run(2); check(near(v.state.y, 53 * 30, 1), "tape: and it comes back by itself (\(v.state.y - 1590))")

        // the line under the cover
        sought = []
        v.press(CGPoint(x: v.plan.cover / 4, y: v.plan.cover + 2)); v.pull(CGPoint(x: v.plan.cover / 2, y: v.plan.cover + 60))
        check(near(v.state.shown, 100, 0.2) && sought.isEmpty, "progress line: shows the place while it is pulled")
        v.release(CGPoint(x: v.plan.cover / 2, y: v.plan.cover + 60))
        check(sought.count == 1 && near(sought[0], 100, 0.2), "progress line: let go, one seek")
        sought = []; v.press(CGPoint(x: 100, y: 100)); v.release(CGPoint(x: 100, y: 100)); check(sought.isEmpty, "a press on the cover seeks nowhere")

        // the hand on the tape must not take the window along; the cover and the place under it do
        func moves(_ p: CGPoint) -> Bool { v.hitTest(v.convert(p, to: nil))?.mouseDownCanMoveWindow ?? true }
        check(!moves(CGPoint(x: x, y: n)) && !moves(CGPoint(x: 100, y: v.plan.cover + 2)) && moves(CGPoint(x: 100, y: 100)) && moves(CGPoint(x: 100, y: v.plan.cover + 100)), "the window goes with the cover, not with the tape")
        window.contentView = nil; window.close()
    }

    // MARK: The screen in the real window

    @MainActor private static func nowScreenCheck() {
        let R = PreviewRenderer.self
        R.theme.preset = .black
        let base = PretendBase(); base.get = PretendBase.rec(PreviewFixtures.track(0).title, PreviewFixtures.track(0).artist, PreviewFixtures.track(0).durationMs / 1000, synced: "[00:10.00]one\n[00:20.00]two\n[01:04.00]three")
        var answer: Bool?
        let lyrics = LyricsModel(client: base.client, load: { answer }, save: { answer = $0 })
        let player = NowPlayingBridge(), mini = MiniPlayer(), now = NowScreen(lyrics: lyrics)
        let up = PreviewFixtures.queue.upcoming, first = PreviewFixtures.queue.current
        func state(_ t: Track, _ p: Double) -> TrackState { var s = PreviewFixtures.playing; s.title = t.title; s.artist = t.artist; s.trackURL = t.permalinkURL; s.artworkURL = t.artworkURL; s.duration = t.durationMs / 1000; s.position = p; return s }
        now.attach(player: player, mini: mini)
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 1180, height: 780), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: NowOverlay(now: now, player: player, accent: .white).frame(width: 1180, height: 780))
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.contentView = nil; window.close() }

        now.open(); check(now.phase == .closed && !now.available, "big screen: nothing plays, nothing opens")
        player.queue.showPreview(current: first, upcoming: up); player.showPreview(state(first.track, 64))
        pump(0.2) { false }
        for p in DesignPreset.allCases where !p.plain { SQDesign.preset = p; now.open(); check(now.phase == .closed && !now.available, "big screen: not in \(p.rawValue)") }
        SQDesign.preset = .black
        now.open()
        check(now.phase == .opening && !now.under.covered, "big screen: opens, the pages under it are still there")
        pump(2) { now.phase == .open }
        check(now.phase == .open && now.under.covered && now.under.coverAway && now.tape != nil, "big screen: open, nothing is drawn under it")
        pump(0.8) { false }
        check(now.side == .question && base.requests.isEmpty, "words: asked first, nothing was sent")
        lyrics.decide(false); pump(0.8) { false }
        check(now.side == .sound && now.hasWords && base.requests.isEmpty, "words: \"Не надо\": nothing was sent")
        now.openWords(); check(now.side == .question && base.requests.isEmpty, "words: the button asks once more")
        lyrics.decide(true); pump(3) { now.side == .words }
        check(now.side == .words && base.requests.count == 1 && now.tape?.face?.words?.lines.count == 3, "words: found, on the tape")
        now.tab = .queue; check(now.side == .queue && now.tape?.aside == true && now.tape?.showsWords == false, "queue: in the place of the words")
        now.openWords(); check(now.side == .words && now.tape?.aside == false, "and the words again")

        // the mouse: every place of the screen belongs to what is seen there
        if let content = window.contentView, let v = now.tape {
            func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? { content.superview.map { content.hitTest($0.convert(v.convert(CGPoint(x: x, y: y), to: nil), from: nil)) } ?? nil }
            let l = v.plan
            check(hit(l.cover + 30, 300) === v && hit(l.textX + 60, l.needle + 60) === v && hit(l.size.width - 60, 500) === v, "mouse: the sound and the words take it")
            check(hit(l.cover / 2, l.cover + 2) === v, "mouse: the progress line takes it")
            check(hit(l.cover / 2, l.cover / 2)?.mouseDownCanMoveWindow == true && hit(l.cover / 2, l.cover / 2)?.superview === v, "mouse: the cover moves the window")
            for (what, x, y) in [("close", l.size.width - 36, 34.0), ("play", 141.0, l.cover + 131), ("volume", l.cover - 60, l.cover + 131)] as [(String, CGFloat, CGFloat)] {
                let h = hit(x, y); check(h != nil && h !== v && h?.superview !== v, "mouse: the button \(what) is above the tape (\(h.map { String(describing: type(of: $0)) } ?? "nothing"))")
            }
            check(v.line(at: CGPoint(x: l.textX + 5, y: l.needle)) != nil || v.line(at: CGPoint(x: l.textX + 5, y: l.needle - 12)) != nil, "mouse: the line that is sung is under the needle (\(v.state.shown))")
        } else { check(false, "mouse: no view") }

        // keys
        check(now.key(124, plain: true) && now.key(124, plain: true) && near(now.tape?.state.shown ?? 0, 74, 1.2) && now.sought.isEmpty, "→ twice: ten seconds on, the player is not troubled yet (\(now.tape?.state.shown ?? 0))")
        pump(1) { !now.sought.isEmpty }
        check(now.sought.count == 1 && near(now.sought[0], 74, 1.2), "→ → : one seek (\(now.sought))")
        check(!now.key(124, plain: false) && !now.key(0, plain: true) && !now.key(49, plain: true, responder: NSTextView()), "other keys, keys with ⌘ and typing are left alone")
        mini.openCard(); pump(1) { mini.cardOpen }
        check(mini.cardOpen && !now.key(53, plain: true) && now.phase == .open, "Esc belongs to the player card while it is open"); mini.closeCard()

        // tracks: the queue and the state tell of the new one one after the other
        func go(_ e: QueueEntry, _ rest: [QueueEntry]) -> Double? {
            player.queue.showPreview(current: e, upcoming: rest)
            guard now.song?.entry != e.id else { return nil }                     // not before the state agrees
            var got: Double?; now.changed = { got = $0 }
            player.showPreview(state(e.track, 0)); now.changed = nil
            return got
        }
        pump(0.1) { false }
        check(go(up[0], Array(up.dropFirst())) == 1, "the next track comes from below"); pump(0.1) { false }
        check(go(first, up) == -1, "the one before comes from above"); pump(0.1) { false }
        check(go(up[2], Array(up.dropFirst(3))) == 1, "one chosen in the queue comes from below"); pump(0.1) { false }
        var again = 0; now.changed = { _ in again += 1 }; player.showPreview(state(up[2].track, 3)); player.showPreview(state(up[2].track, 0)); now.changed = nil
        check(again == 0, "the same track again is no change")

        // closing
        now.close()
        check(now.phase == .closing && !now.under.covered, "big screen: the pages are back before it goes")
        pump(2) { now.phase == .closed }
        check(now.phase == .closed && !now.under.coverAway && now.song == nil && lyrics.song == nil, "big screen: closed, and nobody is asked for words any more")
        now.open(); pump(0.1) { false }; now.close(); pump(0.1) { false }
        pump(1) { now.phase == .closed }; check(now.phase == .closed && !now.under.covered, "closed in the middle of opening")
        now.open(); pump(2) { now.phase == .open }
        check(now.key(53, plain: true) && now.phase == .closing, "Esc closes it"); pump(1) { now.phase == .closed }
        now.open(); pump(2) { now.phase == .open }
        SQDesign.preset = .white; now.themeChanged(); check(now.phase == .open && now.under.covered, "another plain theme: it stays")
        SQDesign.preset = .ribs; now.themeChanged(); check(now.phase == .closed && !now.under.covered, "a theme without it: gone at once")
        SQDesign.preset = .black; now.open(); pump(2) { now.phase == .open }
        player.queue.showPreview(current: nil, upcoming: []); player.showPreview(TrackState()); pump(0.1) { false }
        check(now.phase == .closed && !now.under.covered, "nothing plays any more: it closes")
    }
}
