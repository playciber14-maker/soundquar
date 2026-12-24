import AppKit
import Foundation
import Metal

/// Checks of the "На рёбрах" theme: the New Year season, the spine, the films, the pencil title, the drawing itself.
extension SelfTest {
    @MainActor
    static func ribsChecks() {
        // --- the season
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Bangkok")!
        func day(_ s: String, _ c: Calendar? = nil) -> Date {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = (c ?? cal).timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"
            return f.date(from: s)!
        }
        for (d, on) in [("2026-11-30 23:59", false), ("2026-12-01 00:00", true), ("2026-12-31 23:59", true), ("2027-01-01 00:00", true),
                        ("2027-01-14 23:59", true), ("2027-01-15 00:00", false), ("2027-07-01 12:00", false)] {
            check(Season.inSeason(day(d), cal) == on, "season: \(d) is \(on ? "in" : "out")")
        }
        check(Season.dressed("always", day("2027-07-01 12:00")) && !Season.dressed("off", day("2026-12-24 12:00")), "season: always and off")
        check(Season.dressed("nonsense", day("2026-12-24 12:00")) && !Season.dressed("nonsense", day("2027-07-01 12:00")), "season: an unknown setting follows the calendar")
        for (d, n) in [("2026-12-01 00:00", 31), ("2026-12-24 02:30", 8), ("2026-12-30 12:00", 2), ("2026-12-31 23:59", 1), ("2027-01-15 00:00", 351), ("2028-02-01 12:00", 335)] {
            check(Season.daysLeft(day(d), cal) == n, "days left on \(d): \(String(describing: Season.daysLeft(day(d), cal)))")
        }
        check(Season.daysLeft(day("2027-01-01 00:00"), cal) == nil && Season.daysLeft(day("2027-01-14 23:59"), cal) == nil, "days left: it has come")
        var ny = cal; ny.timeZone = TimeZone(identifier: "America/New_York")!
        check(Season.daysLeft(day("2026-10-20 23:30", ny), ny) == 73, "days left: over a change of the clocks")
        check([1, 2, 5, 8, 11, 12, 21, 22, 25, 111, 351].map(Plural.days) == ["день", "дня", "дней", "дней", "дней", "дней", "день", "дня", "дней", "дней", "день"], "days: endings")

        // --- the spine
        check([0, 30, 150, 3600].map { XRayModel.vertebrae(duration: $0) } == [54, 24, 38, 72], "spine: vertebrae for unknown, short, usual and hour-long tracks")
        let bars = (0..<120).map { 0.5 + 0.4 * sin(Double($0) * 0.2) }
        let h = XRayModel.heights(bars, 38)
        check(h.count == 38 && h.max() == 1 && h.allSatisfy { $0 > 0 && $0 <= 1 }, "spine: heights fill 0...1")
        check(XRayModel.heights([], 5) == [0.3, 0.3, 0.3, 0.3, 0.3] && XRayModel.heights([0, 0, 0], 3) == [0.3, 0.3, 0.3], "spine: no loudness, an even spine")
        check(XRayModel.heights([0.2, 0.4], 12).count == 12, "spine: more vertebrae than bars")
        let s = XRayModel.stretch(bars)
        check(zip(bars.indices.dropFirst(), bars.indices).allSatisfy { (bars[$0] >= bars[$1]) == (s[$0] >= s[$1]) || abs(bars[$0] - bars[$1]) < 0.2 } && s.allSatisfy { $0 >= 0.07 && $0 <= 1 },
              "spine: spreading the loudness keeps its order")

        // --- the films
        for ny in [true, false] {
            let set = XRayFilm.set(newYear: ny)
            for i in set.indices {
                let four = (0..<4).map { set[(i + $0) % set.count] }, x = XRayModel.places(four)
                check(x[3] + four[3].size.width <= 1257 && x == x.sorted() && x[0] == 476, "films: four of them stay on the table (\(four.map(\.rawValue)))")
            }
        }
        let m = XRayModel(record: true, spine: true)
        m.newYear = true; m.setDuration(150); m.setFilms(["a", "b", "c", "d"]); for _ in 0..<120 { m.step(1.0 / 60) }
        let had = Dictionary(uniqueKeysWithValues: m.films.map { ($0.key, $0.scene) })
        m.setFilms(["b", "c", "d", "e"]); for _ in 0..<180 { m.step(1.0 / 60) }
        check(m.films.map(\.key).sorted() == ["b", "c", "d", "e"] && ["b", "c", "d"].allSatisfy { k in m.films.first { $0.key == k }?.scene == had[k] }, "films: the ones that stay keep their picture")
        check(Set(m.films.map(\.scene)).count == 4, "films: four different pictures")
        m.newYear = false
        for _ in 0..<180 { m.step(1.0 / 60) }
        check(m.films.count == 4 && m.films.allSatisfy { $0.scene != .skate }, "films: no skate out of season")
        m.setFilms([]); for _ in 0..<180 { m.step(1.0 / 60) }
        check(m.films.isEmpty, "films: nothing next, nothing hangs")
        // seeking on the model
        m.scrub(to: 0.5); check(abs(m.fraction - 0.5) < 0.001, "spine: scrub to the middle")
        m.scrub(to: 1); check(m.t < 150 && m.t > 149, "spine: the end of the drag stays inside the track")
        m.scrub(to: -3); check(m.t == 0, "spine: never before the start")

        // --- the pencil title
        AppResources.registerFonts()
        check(["Marck Script", "FiraSansCondensed-Regular", "FiraSansCondensed-SemiBold"].allSatisfy { NSFont(name: $0, size: 12) != nil }, "ribs: bundled fonts are registered")
        check(PencilTitle.hasLetters("Съешь ещё этих мягких французских булок, да выпей чаю Ёё №5 — Night Drive (feat. X) [Remix]", "Marck Script"), "title: Russian and English are written by hand")
        check(!PencilTitle.hasLetters("夜に駆ける", "Marck Script") && !PencilTitle.hasLetters("Love 🖤", "Marck Script"), "title: letters the hand does not have")
        for t in ["A", "Night Drive", "Колокола под водой", "夜に駆ける", "", "   ", "Suuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuuperlongword", "A very long title of a very long song that nobody will ever read to its end (feat. Somebody Else) [Extended Mix]"] {
            for w in [269.0, 448, 660] {
                let f = PencilTitle.fit(t, size: max(56, 92 * w / 448), width: w)
                check((1...2).contains(f.lines.count) && f.width <= w + 0.5 && f.size >= 18, "title: «\(t.prefix(20))» in \(Int(w)) → \(f.lines.count) lines of \(Int(f.size))")
                check(PencilTitle.height(t, size: 92, width: w).isFinite, "title: height")
            }
        }
        check(PencilTitle.fit("Night Drive", size: 92, width: 448).lines.count == 1, "title: a short one stays in one line")
        for w in [788.0, 1000, 1280, 1368, 1800, 2400] {
            let l = RibsLayout(width: w, tally: true, words: 150)
            check(l.actionsY >= l.titleY + l.words && l.spineY >= l.actionsY + 46 + 30 && l.titleX + l.titleWidth <= l.tallyX + 1, "table \(Int(w)): words, buttons, spine and the count do not meet")
        }

        pages(check)

        // --- the drawing: shaders compile, every bone is in the atlas, the picture is what it should be
        guard MTLCreateSystemDefaultDevice() != nil else { print("no Metal here: the X-ray drawing is not checked"); return }
        let was = AppMode.preview; AppMode.preview = true; defer { AppMode.preview = was }      // builds the engine at once
        XRayEngine.prepare()
        guard let e = XRayEngine.shared else { check(false, "x-ray: the engine starts"); return }
        XRayPose.missing = []
        for ny in [true, false] {
            for f in [XRayFilm.hand, .skate, .skull, .teeth, .knee] where ny || f != .skate {
                for i in 0...20 { check(!f.pose(e.parts, f.duration * Double(i) / 20, pend: 0.1, newYear: ny).parts.isEmpty, "x-ray: \(f) at \(i)") }
            }
            _ = XRayRecord.pose(e.parts, ribs: m.ribs, toys: m.toys, beat: 0.5, newYear: ny)
        }
        check(XRayPose.missing.isEmpty, "x-ray: bones not in the atlas: \(XRayPose.missing.sorted())")
        func pixel(_ i: CGImage, _ x: Double, _ y: Double) -> [Int] {
            guard let c = NSBitmapImageRep(cgImage: i).colorAt(x: Int(x * Double(i.width)), y: Int(y * Double(i.height))) else { return [] }
            return [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        for ny in [true, false] {
            let r = XRayModel(record: true, spine: false); r.newYear = ny; r.setPlaying(true); r.settle(3)
            var st = XRayStage(size: CGSize(width: 240, height: 240)); st.record = (0, 0, 0.5)
            guard let i = XRayRenderer(e).picture(r, st, scale: 1) else { check(false, "x-ray: a picture of the record"); continue }
            check(pixel(i, 0.01, 0.01) == [0xed, 0xf5, 0xf6], "x-ray: the table's light around the record \(pixel(i, 0.01, 0.01))")
            check((pixel(i, 0.14, 0.4).max() ?? 255) < 170 && (pixel(i, 0.5, 0.5).min() ?? 0) > 200, "x-ray: dark film and a hole in the middle \(pixel(i, 0.14, 0.4)) \(pixel(i, 0.5, 0.5))")
        }
        let sp = XRayModel(record: false, spine: true); sp.newYear = false; sp.fixedVertebrae = 20; sp.setDuration(100); sp.report(position: 50); sp.settle(3)
        var st = XRayStage(size: CGSize(width: 400, height: 40)); st.spine = (CGRect(x: 0, y: 0, width: 400, height: 40), 0.21, 4, 1)
        if let i = XRayRenderer(e).picture(sp, st, scale: 2) {
            // the middles of a played and of a coming vertebra
            let on = pixel(i, 4.5 / 20, 0.5), off = pixel(i, 15.5 / 20, 0.5)
            check(on.count == 3 && on[0] > on[2] + 40, "spine: played vertebrae are red \(on)"); check(off.count == 3 && off[2] > off[0] + 20, "spine: the coming ones are blue \(off)")
        } else { check(false, "x-ray: a picture of the spine") }

        // --- the mouse: a drag moves the place at once and asks the player once, at its end
        let w = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 400, height: 30), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; defer { w.close() }
        let v = XRayView(kind: .strip); v.frame = NSRect(x: 0, y: 0, width: 400, height: 30); w.contentView = v
        let player = NowPlayingBridge(); var now = TrackState(); now.title = "Night Drive"; now.duration = 100; now.position = 10; now.playing = true
        player.showPreview(now); v.bind(player.clock)
        var asked: [Double] = []; v.onSeek = { asked.append($0) }
        func mouse(_ t: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: 15), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        check(!v.mouseDownCanMoveWindow, "strip: dragging it does not move the window")
        check(abs(v.model.fraction - 0.1) < 0.01, "strip: starts at the player's place (\(v.model.fraction))")
        v.mouseDown(with: mouse(.leftMouseDown, 200)); check(abs(v.model.fraction - 0.5) < 0.01 && asked.isEmpty, "strip: a press shows the new place, asks nothing yet")
        now.position = 11; player.showPreview(now); check(abs(v.model.fraction - 0.5) < 0.01, "strip: the player's old place does not pull the mark back during the drag")
        v.mouseDragged(with: mouse(.leftMouseDragged, 300)); v.mouseUp(with: mouse(.leftMouseUp, 300))
        check(asked.count == 1 && abs(asked[0] - 0.75) < 0.01, "strip: one request at the end of the drag (\(asked))")
        now.position = 12; player.showPreview(now); check(abs(v.model.fraction - 0.75) < 0.01, "strip: a late report of the old place is not shown")
        now.position = 75.2; player.showPreview(now); check(abs(v.model.t - 75) < 0.5, "strip: the confirmed place stays")
        now.duration = 0; player.showPreview(now); asked = []
        v.mouseDown(with: mouse(.leftMouseDown, 100)); v.mouseUp(with: mouse(.leftMouseUp, 100)); check(asked.isEmpty, "strip: nothing to seek in a track of unknown length")
    }

    /// The pages of the theme (24.12.2026): what does not need a window.
    @MainActor private static func pages(_ check: (Bool, String) -> Void) {
        // History: one rib a play, days in their order, the garland goes from every rib to the next one
        func t(_ i: Int) -> Track { Track(json: ["id": i, "title": "T\(i)", "duration": 1000, "permalink_url": "https://soundcloud.com/a/\(i)", "user": ["id": 1, "username": "A"]] as [String: Any])! }
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let entries = (0..<9).map { HistoryEntry(track: t($0 % 4), playedAt: noon.addingTimeInterval(-Double($0 / 3) * 86_400 - Double($0) * 60)) }
        let days = HistoryDays.group(entries), pieces = RibsHistory.pieces(days) { $0.id == 1 }
        var plays = 0, rings = 0, ends = 0, tails = 0
        for p in pieces {
            guard case .play(_, let at, let share, let next, let end, let ring) = p else { continue }
            check(at == plays, "history: rib \(at) is in its place"); plays += 1
            check(share > 0.5 && share <= 1, "history: rib \(at) fits the film (\(share))")
            if ring { rings += 1 }; if end { ends += 1 }; if next == nil { tails += 1 }
        }
        check(plays == 9 && ends == days.count && tails == 1 && days.count == 3, "history: 9 plays, 3 days, one end of the garland (\(plays), \(ends), \(tails))")
        check(rings == 1, "history: only the last play of the playing track is circled (\(rings))")
        check(Set(pieces.map(\.id)).count == pieces.count, "history: every piece has its own name")
        check(RibsHistory.pieces([]).isEmpty, "history: empty")
        for n in 1...40 { for j in 0..<n { let s = RibsHistory.share(j, of: n); if s < 0.5 || s > 1 { check(false, "history: rib \(j) of \(n): \(s)") } } }
        for w in [190.0, 300] { let s = Spine(w); check(s.end(1).x + 19 <= s.width, "history: the longest rib with its bulb stays on a film \(Int(w)) wide (\(s.end(1).x))") }

        // Catalog: twelve bones, every one has a side, a line and a box on the map
        check(Set(Skeleton.left + Skeleton.right) == Set(0..<12) && Skeleton.left.count + Skeleton.right.count == 12, "catalog: every bone has one label")
        check(Skeleton.leftY.count == 6 && Skeleton.rightY.count == 6 && zip(Skeleton.leftY, Skeleton.leftY.dropFirst()).allSatisfy { $1 - $0 >= 40 } && zip(Skeleton.rightY, Skeleton.rightY.dropFirst()).allSatisfy { $1 - $0 >= 40 }, "catalog: labels do not touch")
        check(RibsFilm.skeletonBoxes.count == 12 && RibsFilm.skeletonBoxes.allSatisfy { $0.width > 0.02 && $0.height > 0.01 }, "catalog: twelve bones on the map")
        for i in 0..<12 { check(RibsFilm.skeletonBone(i, Skeleton.all(true)) != nil, "catalog: bone \(i) lights up") }
        check(RibsFilm.skeletonBone(at: CGPoint(x: 0.99, y: 0.01)) == nil && RibsFilm.skeletonBone(at: CGPoint(x: -1, y: 5)) == nil, "catalog: bare film is no bone")
        for i in 0..<5 { check(RibsFilm.finger(i, share: 0.5, tint: .red, ["hand"]) != nil, "library: finger \(i) lights up") }
        check(RibsFilm.fingerEnd(0) >= 1 && RibsFilm.fingerEnd(1) == 50 && RibsFilm.fingerEnd(7) == 50, "library: a finger is lit from its root to its tip")

        // Settings: every section has a name and a place on the skull
        check(SkullSection.allCases.allSatisfy { CGRect(origin: .zero, size: SkullFilm.film).contains($0.bone) } && Set(SkullSection.allCases.map(\.title)).count == 6, "settings: six sections on the skull")

        // every picture the pages use is in the app
        for n in Skeleton.all(true) + ["hand", "hand-ball", "skull", "skull-jaw", "skull-horns", "fish", "chest", "vert", "day", "spine", "row-l", "row-l-end", "row-r", "row-r-end", "strip", "on", "off"] + (0..<6).map({ "b\($0)" }) {
            check(RibsFilm.picture([n], .film, .light) != nil, "film: \(n) is in the app")
        }

        // the garland: every bulb has its own time and never goes out for long
        let plans = (0..<60).map { BulbLight.Light.plan($0) }
        check(plans.allSatisfy { $0.seconds >= 2.4 && $0.seconds <= 4.8 && $0.values.first == 1 && $0.values.last == 1 && $0.values.allSatisfy { $0 > 0.1 && $0 <= 1 } }, "garland: calm twinkling")
        check(Set(plans.map { Int($0.seconds * 1000) }).count > 40, "garland: bulbs do not blink together")

        // grids and words
        for w in stride(from: 300.0, through: 1300, by: 37) { let f = RibsGrid.fit(w, size: 186, gap: 30, most: 200); check(CGFloat(f.n) * f.size + CGFloat(f.n - 1) * 30 <= w + 0.5 && f.n >= 1, "grid \(Int(w))") }
        check(Plural.of(1, "a", "b", "c") == "a" && Plural.of(3, "a", "b", "c") == "b" && Plural.of(12, "a", "b", "c") == "c" && Plural.of(21, "a", "b", "c") == "a" && Plural.of(0, "a", "b", "c") == "c", "plural")

        // text can be read: 4.5 to 1, large and pencil words 3 to 1
        let k = DesignPreset.ribs.tokens
        for (n, a, b, least) in [("words", k.textPrimary, RibsColor.lamp, 4.5), ("second words", k.textSecondary, RibsColor.lamp, 4.5), ("quiet words", k.textMuted, RibsColor.lamp, 4.5), ("quiet words in a field", k.textMuted, RibsColor.well, 4.5),
                                 ("pencil", RibsColor.pencil, RibsColor.lamp, 4.5), ("ink on paper", RibsColor.ink, RibsColor.kraft, 4.5), ("title on paper", 0xb8190f, RibsColor.kraft, 3), ("choice", RibsColor.ink, 0xd7e1e5, 4.5), ("chosen", 0xffffff, RibsColor.ink, 4.5),
                                 ("queue", RibsColor.onFilm, 0x0c1d2e, 4.5), ("queue, artist", RibsColor.onFilmSoft, 0x0c1d2e, 4.5), ("queue, playing", RibsColor.litTitle, 0x0c1d2e, 4.5), ("queue, added", 0xf3be5b, 0x0c1d2e, 4.5)] as [(String, UInt32, UInt32, Double)] {
            check(Contrast.ratio(a, b) >= least, "contrast: \(n) \(String(format: "%.2f", Contrast.ratio(a, b))) of \(least)")
        }
    }
}
