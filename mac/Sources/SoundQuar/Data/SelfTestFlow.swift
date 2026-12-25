import AppKit
import SwiftUI

/// The change of track as a wave (0.14.0): its clock, that it goes with the loudness of the two tracks, and that every view that
/// draws it cleans up after itself.
extension SelfTest {
    @MainActor static func flowCheck() {
        flowClockCheck()
        flowEdgeCheck()
        flowSpineCheck()
        flowViewCheck()
        flowClickCheck()
        flowSoundCheck()
    }

    /// The clock alone, in made-up time.
    @MainActor private static func flowClockCheck() {
        var now = 100.0, moved = 0, began: [TrackFlow.Wave] = []
        let f = TrackFlow { now }
        let sub = f.events.sink { e in if case .began(let w) = e { began.append(w) } else { moved += 1 } }
        defer { sub.cancel() }
        func near(_ a: Double, _ b: Double, _ d: Double = 0.02) -> Bool { abs(a - b) <= d }
        check(f.progress == 1 && f.left == 0 && f.wave == nil, "flow: nothing going on: the wave is over")

        f.take(.began(seconds: 6, tail: 5))
        now += 1
        check(began.count == 1 && began[0].mixing && began[0].seconds == 6 && began[0].tail == 5 && f.progress == 0, "flow: a mixed wave stands until the new track moves (\(f.progress))")
        var e = 0.0
        for _ in 0..<60 { now += 0.05; e += 0.05; f.take(.at(e, running: true)) }
        check(moved == 1 && near(f.progress, 0.5) && near(f.left, 3, 0.1), "flow: then it goes by itself, set once (\(moved), \(f.progress))")
        now += 0.05; f.take(.at(e, running: true))
        check(moved == 1 && f.clock.rate == 1, "flow: one late report is not a stop")
        for _ in 0..<4 { now += 0.05; f.take(.at(e, running: true)) }
        let stood = f.progress; now += 5
        check(f.clock.rate == 0 && f.progress == stood && near(stood, 0.5), "flow: the network hangs: the wave stands with the sound (\(f.progress))")
        for _ in 0..<4 { now += 0.05; e += 0.05; f.take(.at(e, running: true)) }
        check(f.clock.rate == 1 && near(f.progress, e / 6), "flow: and goes on with it (\(f.progress), \(e / 6))")
        f.take(.at(e, running: false)); now += 9
        check(f.clock.rate == 0 && near(f.progress, e / 6, 0.001), "flow: pause stops it at once")
        now += 0.05; e += 0.05; f.take(.at(e, running: true)); let before = moved
        now += 0.05; e += 0.35; f.take(.at(e, running: true))
        check(moved == before + 1 && near(f.progress, e / 6, 0.001), "flow: more than \(TrackFlow.slip) s off: set right")
        f.take(.ended); let half = f.progress
        now += TrackFlow.hurry / 2
        check(near(f.progress, half + (1 - half) / 2, 0.01), "flow: cut short: the rest in \(TrackFlow.hurry) s (\(half), \(f.progress))")
        f.take(.at(0.1, running: true)); now += TrackFlow.hurry / 2 + 0.001
        check(f.progress == 1, "flow: nothing said after the end counts (\(f.progress))")

        f.take(.began(seconds: 0, tail: 0))
        check(began.count == 2 && !began[1].mixing && began[1].id != began[0].id && f.progress == 0, "flow: a plain change is a wave of its own")
        now += TrackFlow.short / 2; let rate = f.clock.rate
        f.take(.ended); f.take(.at(0.3, running: false))
        check(near(f.progress, 0.5) && f.clock.rate == rate, "flow: it does not listen to the sound")
        now += TrackFlow.short
        check(f.progress == 1, "flow: and is over after \(TrackFlow.short) s")
        f.take(.began(seconds: 2, tail: 2)); f.take(.at(1.99, running: true)); f.take(.ended); now += 0.02
        check(f.progress == 1 && f.clock.rate >= 1, "flow: at its end nothing slows down")
        // the tint of the background and the edge ask the newest one
        check(TrackFlow.current === f, "flow: the background finds it")
    }

    /// Nothing of the new track before the wave, nothing of the old one after it, in every theme and size.
    @MainActor private static func flowEdgeCheck() {
        func alpha(_ i: CGImage, _ x: Int, _ y: Int) -> Int {
            guard let d = i.dataProvider?.data, let p = CFDataGetBytePtr(d) else { return -1 }
            return Int(p[y * i.bytesPerRow + x * 4 + 3])
        }
        for kind in [FlowEdge.Kind.soft, .smoke, .pixel, .film] {
            for (size, soft) in [(CGSize(width: 250, height: 250), 0.24), (CGSize(width: 52, height: 52), 0.34), (CGSize(width: 896, height: 30), 0.05), (CGSize(width: 150, height: 16), 0.05), (CGSize(width: 250, height: 250), 0.3)] {
                let e = FlowEdge(kind, size, soft: soft), name = "\(kind.rawValue) \(Int(size.width))x\(Int(size.height))"
                check(e.place(0) < 0 && e.place(1) > size.width && abs(e.place(0.5) - size.width / 2) < 0.01, "flow edge \(name): from outside to outside")
                guard let over = e.picture(leaving: false), let away = e.picture(leaving: true) else { check(false, "flow edge \(name): no picture"); continue }
                let w = Int(size.width), end = over.width - w
                // at the end the first `w` columns lie over the view (`leaving`: at the beginning the last ones)
                var full = 255, clear = 0, gone = 255
                for y in 0..<over.height {
                    for x in [0, w / 2, w - 1] { full = min(full, alpha(over, x, y)); gone = min(gone, alpha(away, end + x, y)) }
                    clear = max(clear, alpha(over, over.width - 1, y))
                }
                check(full >= 250, "flow edge \(name): at the end the new one is whole (\(full))")
                check(gone >= 250, "flow edge \(name): at the start the old one is whole (\(gone))")
                check(clear <= 5, "flow edge \(name): clear before it (\(clear))")
            }
        }
    }

    /// "На рёбрах": the vertebrae change behind the beam.
    @MainActor private static func flowSpineCheck() {
        let m = XRayModel(record: false, spine: true)
        m.fixedVertebrae = 20
        let old = [Double](repeating: 0.9, count: 40), new = [Double](repeating: 0.1, count: 39) + [1]     // the loudest bar is the full height
        m.setBars(old); m.setDuration(400); m.report(position: 390); m.setPlaying(true)
        for _ in 0..<90 { m.step(1.0 / 30) }
        check(m.spine.amp.allSatisfy { $0 > 0.6 } && m.spine.want.filter { $0 }.count >= 19, "flow spine: the old song first")
        let left = m.t
        m.beginSweep()
        m.setDuration(160); m.report(position: 0); m.setPlaying(true); m.setBars(new)
        check(m.sweep != nil && m.spine.want.filter { $0 }.count >= 19, "flow spine: before the beam nothing changes (\(m.spine.want.filter { $0 }.count))")
        for i in 1...45 { m.sweep(to: Double(i) / 90, passed: Double(i) / 30); m.step(1.0 / 30) }
        for _ in 0..<60 { m.step(1.0 / 30) }
        let a = m.spine.amp
        check(a[0..<9].allSatisfy { $0 < 0.45 } && a[11...].allSatisfy { $0 > 0.6 }, "flow spine: half way: the new song on the left, the end of the old one on the right (\(a.map { Int($0 * 10) }))")
        check(m.spine.want[1..<10].allSatisfy { !$0 } && m.spine.want[10..<19].allSatisfy { $0 }, "flow spine: the lights too (\(m.spine.want))")
        check(abs((m.sweep?.fraction ?? 0) - (left + 1.5) / 400) < 0.001, "flow spine: the old song goes on to its end (\(m.sweep?.fraction ?? 0))")
        m.fixedVertebrae = 12; m.step(1.0 / 30)
        check(m.sweep?.heights.count == 12 && m.spine.want[7..<11].allSatisfy { $0 }, "flow spine: another width in the middle")
        m.sweep(to: 1, passed: 3)
        for _ in 0..<90 { m.step(1.0 / 30) }
        check(m.sweep == nil && m.spine.want[1...].allSatisfy { !$0 } && m.spine.amp.dropLast().allSatisfy { $0 < 0.45 }, "flow spine: at the end only the new song")
        m.motion = .still; m.beginSweep()
        check(m.sweep == nil, "flow spine: no beam in a still picture")
    }

    /// The views in a window off the screen: they show the wave as long as it goes and then nothing of it is left.
    @MainActor private static func flowViewCheck() {
        let keep = FlowMotion.forced
        defer { FlowMotion.forced = keep }
        FlowMotion.forced = .wave
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 600, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func picture(_ c: NSColor) -> CGImage {
            let x = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            x.setFillColor(c.cgColor); x.fill(CGRect(x: 0, y: 0, width: 40, height: 40)); return x.makeImage()!
        }
        let one = picture(.red), two = picture(.green), three = picture(.blue)
        func url(_ s: String) -> URL { URL(string: "https://example.invalid/\(s)")! }
        func song(_ position: Double, _ duration: Double) { var s = TrackState(); s.title = "x"; s.position = position; s.duration = duration; s.playing = true; player.showPreview(s) }
        let flow = TrackFlow(), player = NowPlayingBridge(), clock = player.clock
        let wave = SmoothWaveView(frame: NSRect(x: 0, y: 0, width: 400, height: 30)), cover = CoverWaveView(frame: NSRect(x: 0, y: 40, width: 200, height: 200))
        let words = FlowSwapView(NSHostingController(rootView: AnyView(Text("one"))), key: "1"); words.frame = NSRect(x: 220, y: 40, width: 200, height: 40)
        for v in [wave, cover, words] as [NSView] { window.contentView!.addSubview(v) }
        wave.bind(clock); wave.bind(flow); cover.bind(flow); words.bind(flow)
        wave.bars = [Double](repeating: 0.5, count: 60)
        window.contentView!.layoutSubtreeIfNeeded(); window.orderFrontRegardless()
        song(98, 100)
        cover.show(url("1"), one, film: nil)
        pump(0.1) { false }
        func layers(_ v: NSView) -> Int { v.layer?.sublayers?.count ?? 0 }
        func coverLayers() -> Int { cover.layer?.sublayers?.first?.sublayers?.count ?? 0 }
        func hidden() -> Bool { cover.layer?.sublayers?.first?.isHidden ?? false }
        func text(_ s: String, _ key: String) { words.show(AnyView(Text(s)), key: key) }
        let rest = (wave: layers(wave), words: layers(words))
        check(hidden() && wave.edgeForTests == nil, "flow views: at rest there is no wave")

        // a mixed change: with the clock of the sound
        flow.take(.began(seconds: 2, tail: 2))
        check(!hidden(), "flow views: the old cover stays until the new one is there")
        song(0, 80); wave.bars = [Double](repeating: 0.3, count: 60); cover.show(url("2"), two, film: nil); text("two", "2")
        let t0 = CACurrentMediaTime()
        check(cover.runs.count == 1 && words.leaving != nil && wave.edgeForTests != nil, "flow views: cover, words and waveform change together")
        var worst = 0.0
        for _ in 0..<14 {
            let e = CACurrentMediaTime() - t0
            flow.take(.at(e, running: true)); CATransaction.flush()
            worst = max(worst, abs((wave.edgeForTests ?? 9) - (CACurrentMediaTime() - t0) / 2))
            pump(0.05) { false }
        }
        check(worst < 0.07, "flow views: the edge is where the sound is (\(worst))")
        let at = CACurrentMediaTime() - t0
        flow.take(.at(at, running: false)); CATransaction.flush()
        pump(0.4) { false }
        check(abs((wave.edgeForTests ?? 9) - at / 2) < 0.01 && cover.runs.count == 1, "flow views: pause holds the picture (\(wave.edgeForTests ?? 9), \(at / 2))")
        // Next in the middle: the rest goes quickly, the next wave comes over it
        flow.take(.ended); flow.take(.began(seconds: 0, tail: 0))
        song(0, 60); cover.show(url("3"), three, film: nil); wave.bars = [Double](repeating: 0.8, count: 60); text("three", "3")
        check(cover.runs.count == 2 && wave.run != nil && !(wave.run?.follows ?? true), "flow views: Next in the middle: one wave over the other (\(cover.runs.count))")
        pump(1.5) { false }
        check(cover.runs.isEmpty && hidden() && coverLayers() == 1, "flow views: afterwards the live cover alone (\(coverLayers()))")
        check(layers(wave) == rest.wave && wave.edgeForTests == nil && layers(words) == rest.words && words.leaving == nil, "flow views: and nothing of the wave is left (\(layers(wave)), \(layers(words)))")

        // the picture comes late; the waveform never does
        flow.take(.began(seconds: 0, tail: 0)); song(0, 50); wave.bars = []
        pump(0.5) { false }
        check(!hidden() && cover.runs.isEmpty && wave.run == nil, "flow views: without the new pictures the old ones stay")
        cover.show(url("4"), one, film: nil)
        check(cover.runs.count == 1, "flow views: a late cover still comes as a wave")
        pump(2) { wave.run != nil }
        check(wave.run != nil, "flow views: without a waveform the line comes after \(SmoothWaveView.wait) s")
        pump(1.2) { false }
        check(hidden() && layers(wave) == rest.wave, "flow views: both end")
        // the same cover again (an album): nothing to show, and it is let go
        flow.take(.began(seconds: 0, tail: 0)); cover.show(url("4"), one, film: nil)
        pump(CoverWaveView.wait + 0.8) { hidden() }
        check(hidden() && cover.runs.isEmpty, "flow views: the same cover: no wave, nothing left over it")
        // Next, and a mixing right after it: the end of the first wave does not cut the second short
        flow.take(.began(seconds: 0, tail: 0)); cover.show(url("4a"), two, film: nil); pump(0.15) { false }
        flow.take(.began(seconds: 3, tail: 3)); cover.show(url("4b"), three, film: nil); flow.take(.at(0, running: true))
        pump(0.9) { false }
        check(!hidden() && cover.runs.last?.wave.seconds == 3, "flow views: the end of the first wave leaves the second alone (\(cover.runs.map(\.wave.seconds)))")
        flow.take(.ended); pump(1.5) { hidden() }
        check(hidden() && cover.runs.isEmpty, "flow views: then both are gone")
        // a new size in the middle: the wave ends instead of being drawn wrong
        wave.bars = [Double](repeating: 0.4, count: 60)
        flow.take(.began(seconds: 3, tail: 3)); cover.show(url("5"), two, film: nil); wave.bars = [Double](repeating: 0.6, count: 60); flow.take(.at(0.1, running: true))
        cover.setFrameSize(NSSize(width: 120, height: 120)); wave.setFrameSize(NSSize(width: 300, height: 30)); window.contentView!.layoutSubtreeIfNeeded(); cover.layout(); wave.layout()
        check(hidden() && layers(wave) == rest.wave, "flow views: another size ends it")
        flow.take(.ended)

        // little movement, and none
        FlowMotion.forced = .fade
        flow.take(.began(seconds: 0, tail: 0)); cover.show(url("6"), three, film: nil); wave.bars = [Double](repeating: 0.2, count: 60)
        let faded = cover.layer?.sublayers?.first?.sublayers?.last?.sublayers ?? []
        check(cover.runs.count == 1 && faded.count == 1 && faded[0].animationKeys() == ["opacity"], "flow views: reduced motion: the new cover only appears (\(faded.map { $0.animationKeys() ?? [] }))")
        check(cover.runs.first?.wave.seconds == TrackFlow.hurry, "flow views: and quickly")
        pump(1) { false }
        check(hidden() && layers(wave) == rest.wave, "flow views: reduced motion ends too")
        FlowMotion.forced = FlowMotion.none
        flow.take(.began(seconds: 4, tail: 4)); cover.show(url("7"), one, film: nil); wave.bars = [Double](repeating: 0.7, count: 60); text("seven", "7")
        check(hidden() && cover.runs.isEmpty && layers(wave) == rest.wave && words.leaving == nil, "flow views: nobody sees the window: nothing is drawn")
        FlowMotion.forced = nil
        window.orderOut(nil)
        check(FlowMotion.now(cover) == .none, "flow views: a window that is not shown counts as unseen")
    }

    /// What lies over the cover and holds the names lets every click through; the line of the small window takes its own.
    @MainActor private static func flowClickCheck() {
        let was = AppMode.preview, preset = SQDesign.preset
        AppMode.preview = true
        defer { AppMode.preview = was; SQDesign.preset = preset }
        for look in [DesignPreset.classic, .ribs] {
            PreviewRenderer.theme.preset = look
            let player = NowPlayingBridge(), mini = MiniPlayer(); var opened = 0, sought: [Double] = []
            mini.showMain = { opened += 1 }
            player.showPreview(PreviewFixtures.playing)
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: MiniPlayer.size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            let host = MiniHostingView(rootView: MiniPlayerWindowView(player: player, theme: PreviewRenderer.theme, ambience: PreviewRenderer.ambience, mini: mini))
            w.contentView = host; w.orderFrontRegardless()
            defer { w.orderOut(nil); w.contentView = nil; w.close() }
            pump(0.6) { false }
            func all<T: NSView>(_ t: T.Type, _ v: NSView) -> [T] { ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap { all(t, $0) } }
            func middle(_ v: NSView) -> NSPoint { v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil) }
            // hitTest wants the point as the view above sees it (the interface itself counts from the top)
            func hit(_ v: NSView) -> NSView? { host.hitTest(host.superview!.convert(middle(v), from: nil)) }
            func click(_ p: NSPoint, _ n: Int) {
                for i in 1...n {
                    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: i, clickCount: i, pressure: 1)!)
                    }
                }
                pump(0.4) { false }
            }
            let name = "flow clicks (\(look.rawValue))"
            guard let words = all(FlowSwapView.self, host).first else { check(false, "\(name): no names"); continue }
            let under = hit(words)
            check(under != nil && !(under is FlowSwapView) && !under!.isDescendant(of: words), "\(name): the names let the click through (\(String(describing: under.map { type(of: $0) })))")
            if look == .classic {
                guard let cover = all(CoverWaveView.self, host).first, let line = all(SmoothWaveView.self, host).first else { check(false, "\(name): no cover, no line"); continue }
                let there = hit(cover)
                check(there != nil && !(there is CoverWaveView), "\(name): the cover lets the click through (\(String(describing: there.map { type(of: $0) })))")
                click(middle(cover), 2)
                check(opened == 1, "\(name): a double click on the cover opens the app (\(opened))")
                check(hit(line) === line && line.acceptsFirstMouse(for: nil) && !line.mouseDownCanMoveWindow, "\(name): the line takes the first click and does not move the window")
                line.onSeek = { sought.append($0) }
                click(middle(line), 1)
                check(sought.count == 1 && abs((sought.first ?? 0) - 0.5) < 0.03, "\(name): a click on the line seeks (\(sought))")
            }
        }
    }

    /// The real player: the wave goes with the loudness.
    @MainActor private static func flowSoundCheck() {
        let fast = RetryPolicy(delays: [0.01, 0.01, 0.01]), quiet = toneFile(seconds: 4, name: "flow-quiet", amplitude: 0)
        defer { try? FileManager.default.removeItem(at: quiet) }
        let list = (1...6).map { track(nil, id: $0) }
        func make(_ seconds: Double, _ log: @escaping (String) -> Void) -> (NativePlayback, TrackFlow) {
            let pb = NativePlayback(policy: fast, resolve: { _ in StreamSource(url: quiet) }, report: { _ in }, hasOutput: { true }, crossfade: { seconds }, prepareLead: 1.0), f = TrackFlow()
            pb.setVolume(0.5)
            pb.onFlow = { s in
                f.take(s)
                switch s { case .began(let s, _): log(s > 0 ? "mix" : "cut"); case .ended: log("end"); case .at: break }
            }
            pb.onUpcoming = { log("next \($0.id)") }
            return (pb, f)
        }
        // two players at once, to save time: this one plays through
        var log: [String] = [], log2: [String] = [], titles: [String] = []
        let (pb, f) = make(1.5) { log.append($0) }, (two, g) = make(1.5) { log2.append($0) }
        pb.onState = { s in if titles.last != s.title { titles.append(s.title); log.append("shows \(s.title)") } }
        pb.start(list[0], in: Array(list[0..<3]), shuffle: false)
        two.start(list[0], in: list, shuffle: false)
        check(log.first == "cut" && log.contains("shows t1"), "flow sound: the first track is a plain change (\(log))")
        pump(3) { log.contains("next 2") }
        check(log.contains("next 2") && pb.preparedId == nil, "flow sound: the next track is announced as soon as this one plays (\(log))")
        pump(8) { pb.crossfading && two.crossfading }
        check(log.filter { $0 == "next 2" }.count >= 1, "flow sound: the next track is announced before it comes (\(log))")
        check((log.firstIndex(of: "mix") ?? 99) < (log.firstIndex(of: "shows t2") ?? 0), "flow sound: the wave is told before the screen changes (\(log))")
        check(f.wave?.mixing == true && f.wave?.seconds == 1.5, "flow sound: as long as the mixing (\(String(describing: f.wave)))")
        var worst = 0.0, seen = 0
        pump(0.55) {
            guard pb.crossfading, f.clock.rate == 1, pb.playersForTests.current.level > 0.01 else { return false }
            let sound = asin(min(1, pb.playersForTests.current.level / 0.5)) / (.pi / 2)
            worst = max(worst, abs(sound - f.progress)); seen += 1
            return false
        }
        check(seen > 4 && worst < 0.12, "flow sound: the edge stands where the loudness is (\(worst), \(seen) looks)")
        pb.pause(); let held = f.progress
        two.seek(toFraction: 0.1)                                       // the other one: a seek in the middle
        pump(0.35) { false }
        check(f.progress == held && held > 0.1 && held < 0.9, "flow sound: pause holds the wave (\(held), \(f.progress))")
        check(log2.last == "end" && g.progress == 1 && !two.crossfading, "flow sound: a seek in the middle finishes it quickly (\(log2), \(g.progress))")
        two.next()
        check(log2.suffix(1) == ["cut"], "flow sound: Next: a plain change (\(log2))")
        pb.play()
        pump(4) { !pb.crossfading }
        check(log.last == "end" && titles == ["t1", "t2"], "flow sound: then on to the end (\(log))")
        pump(0.4) { false }
        check(f.progress == 1, "flow sound: over (\(f.progress))")
        // the second one goes on into the next mixing: Next in the middle of it
        pump(8) { two.crossfading }
        pump(0.3) { false }
        two.next()
        check(log2.suffix(3) == ["mix", "end", "cut"] || log2.suffix(4).filter { !$0.hasPrefix("next") } == ["mix", "end", "cut"], "flow sound: Next in the middle ends one wave and starts another (\(log2))")
        two.deactivate()
        // the last track of a queue: nothing comes
        pump(9) { titles.last == "t3" && !pb.crossfading }
        let before = log.filter { $0 == "mix" || $0 == "cut" }.count
        pump(6) { !pb.state.playing && pb.state.title == "t3" && pb.state.position == 0 || log.filter { $0 == "mix" || $0 == "cut" }.count != before }
        check(titles.last == "t3" && log.filter { $0 == "mix" || $0 == "cut" }.count == before, "flow sound: the end of the queue is not a change (\(log))")
        pb.deactivate()
    }

    /// One track on repeat, and mixing switched off; beside the other shares.
    @MainActor static func flowRepeatCheck() {
        let fast = RetryPolicy(delays: [0.01]), quiet = toneFile(seconds: 2.5, name: "flow-short", amplitude: 0)
        defer { try? FileManager.default.removeItem(at: quiet) }
        let list = (1...3).map { track(nil, id: $0) }
        var log: [String] = [], log2: [String] = []
        func make(_ seconds: Double, _ say: @escaping (String) -> Void) -> NativePlayback {
            let pb = NativePlayback(policy: fast, resolve: { _ in StreamSource(url: quiet) }, report: { _ in }, hasOutput: { true }, crossfade: { seconds }, prepareLead: 1.0)
            pb.setVolume(0.5)
            pb.onFlow = { s in switch s { case .began(let s, _): say(s > 0 ? "mix" : "cut"); case .ended: say("end"); case .at: break } }
            return pb
        }
        let one = make(1) { log.append($0) }, off = make(0) { log2.append($0) }
        one.setRepeat(.one); one.start(list[0], in: list, shuffle: false); off.start(list[0], in: Array(list[0..<2]), shuffle: false)
        var laps = 0, last = 0.0
        pump(9) { if one.state.position + 1 < last { laps += 1 }; last = one.state.position; return laps >= 1 && off.state.title == "t2" && off.state.position > 0.2 }
        check(laps >= 1 && !log.dropFirst().contains("cut") && !log.contains("mix"), "flow sound: a track on repeat makes no wave (\(log), \(laps))")
        check(log2 == ["cut", "cut"], "flow sound: without mixing every change is a plain one (\(log2))")
        one.deactivate(); off.deactivate()
        // the bridge hands both on
        let b = NowPlayingBridge(), pb = make(0) { _ in }
        var next: [Int] = []
        b.onUpcoming = { next.append($0.id) }
        b.useNative(pb)
        pb.onFlow?(.began(seconds: 3, tail: 3)); pb.onUpcoming?(list[1])
        check(b.flow.wave?.seconds == 3 && next == [2], "flow sound: the bridge tells the views (\(String(describing: b.flow.wave)), \(next))")
    }

    /// The next track's waveform address is known before it plays: nobody is asked for it again.
    @MainActor static func flowExpectCheck() {
        let a = Ambience(); var asked: [String] = []
        a.waveformFor = { asked.append($0.lastPathComponent); return nil }
        let json: [String: Any] = ["id": 5, "title": "t5", "permalink_url": "https://soundcloud.com/x/five", "waveform_url": "https://example.invalid/w.json"]
        let t = Track(json: json)!
        a.expect(t)
        var s = TrackState(); s.title = "t5"; s.trackURL = t.permalinkURL; s.duration = 10; s.playing = true
        a.update(s); pump(0.2) { false }
        s.trackURL = URL(string: "https://soundcloud.com/x/six"); a.update(s); pump(0.2) { false }
        check(asked == ["six"], "flow: the waveform of the track that comes next is known in time (\(asked))")
    }
}
