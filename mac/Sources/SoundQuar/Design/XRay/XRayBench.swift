import AppKit
import SwiftUI

/// `SoundQuar --bench-xray`: the living X-rays of "На рёбрах" in a real on-screen window, on made-up data. Prints frames per second,
/// CPU and the main thread's time per frame for every effects level, and checks that the picture stops when nobody needs it.
/// The window is off the screen; SQ_BENCH_SEEN=1 shows it, SQ_BENCH_HOLD=5 keeps it for some seconds first, to look at it.
@MainActor
enum XRayBench {
    static func views(_ v: NSView) -> [XRayView] { (v as? XRayView).map { [$0] } ?? v.subviews.flatMap(views) }
    /// Takes events as a running app does: without them the window never learns that it is visible.
    static func wait(_ s: Double) {
        let end = Date().addingTimeInterval(s)
        while Date() < end { if let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) } }
    }
    static func cpu() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    /// Scrolls Home up and down 60 times a second and tells how long the main thread works on one step (16.7 ms is the budget).
    static func scrolling(_ host: NSView, _ name: String) {
        guard let scroll = ScrollBench.visibleScrollView(in: host) else { print(name, "no scroll view"); return }
        var y: CGFloat = 0, dir: CGFloat = 1, times: [Double] = []
        let maxY = max(0, (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height)
        for _ in 0..<240 {
            let t0 = CACurrentMediaTime()
            ScrollActivity.touch(); y += dir * 14
            if y > maxY { y = maxY; dir = -1 } else if y < 0 { y = 0; dir = 1 }
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); CATransaction.flush()
            RunLoop.main.run(mode: .default, before: Date())             // timers and tasks that are due now
            times.append((CACurrentMediaTime() - t0) * 1000)
            wait(max(0.001, 1.0 / 60 - (CACurrentMediaTime() - t0)))
        }
        if ProcessInfo.processInfo.environment["SQ_BENCH_STEPS"] != nil { print("slow steps:", times.enumerated().filter { $0.element > 9 }.map { "\($0.offset):\(Int($0.element.rounded()))" }.joined(separator: " ")) }
        let s = times.sorted()
        print(String(format: "scrolling %@: %.1f ms a step, 95%% under %.1f ms, worst %.1f ms, over 16.7 ms: %d of %d", name, times.reduce(0, +) / Double(times.count),
                     s[s.count * 95 / 100], s.last ?? 0, times.filter { $0 > 16.7 }.count, times.count))
    }

    static func run() -> Int32 {
        AppMode.preview = true
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let env = ProcessInfo.processInfo.environment
        app.finishLaunching()
        let unseen = env["SQ_BENCH_SEEN"] == nil             // off the screen, unless asked to be shown
        XRayView.unseen = unseen
        let theme = PreviewRenderer.theme, motion = PreviewRenderer.motion
        var bad = 0
        func check(_ ok: Bool, _ s: String) { print(ok ? "ok    " : "WRONG ", s); if !ok { bad += 1 } }
        theme.preset = .ribs; motion.level = .full
        if let path = env["SQ_TITLE_SHEET"] {                       // a picture of pencil titles of every kind
            let r = ImageRenderer(content: TitleSheet()); r.scale = 2
            guard let i = r.cgImage, let png = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { return 1 }
            return (try? png.write(to: URL(fileURLWithPath: path))) == nil ? 1 : 0
        }
        let (window, host, player, _) = PreviewRenderer.makeWindow(page: .home, size: NSSize(width: 1440, height: 900), onScreen: !unseen)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]      // also when a full-screen app is in front
        window.orderFrontRegardless()
        var s = PreviewFixtures.playing
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { if s.playing { s.position += 1 }; player.showPreview(s) }
        }
        defer { timer.invalidate(); window.orderOut(nil); window.close() }
        wait(2.5)
        let all = views(host)
        if let other = env["SQ_BENCH_PRESET"].flatMap(DesignPreset.init(rawValue:)) {
            window.orderOut(nil); theme.preset = other
            let (w, h, _, _) = PreviewRenderer.makeWindow(page: .home, size: NSSize(width: 1440, height: 900))
            defer { w.orderOut(nil); w.close() }
            wait(2.5); scrolling(h, other.rawValue + " home"); return 0
        }
        guard let table = all.first(where: { $0.kind == .table }), let strip = all.first(where: { $0.kind == .strip }) else { print("no X-ray views"); return 1 }
        print("engine", XRayEngine.shared != nil, "seen", window.occlusionState.contains(.visible), "space", window.isOnActiveSpace,
              "rect", table.visibleRect, "motion", table.model.motion, "asleep", table.asleep, "frames", table.framesDrawn)
        if env["SQ_BENCH_PEEK"] != nil { return 0 }
        if let hold = env["SQ_BENCH_HOLD"].flatMap(Double.init) { print("window", window.windowNumber); fflush(stdout); wait(hold) }

        let only = env["SQ_BENCH_LEVEL"].flatMap(EffectsLevel.init(rawValue:))
        for level in EffectsLevel.allCases where only == nil || only == level {
            motion.level = level; wait(0.8)
            let c0 = cpu(), f0 = table.framesDrawn, g0 = strip.framesDrawn, m0 = table.frameTime + strip.frameTime, t0 = CACurrentMediaTime()
            wait(3.5)
            let dt = CACurrentMediaTime() - t0, f = table.framesDrawn - f0, g = strip.framesDrawn - g0
            print(String(format: "%@: table %.0f fps, strip %.0f fps, %.1f%% CPU, %.2f ms of main thread a frame", level.rawValue, Double(f) / dt, Double(g) / dt,
                         (cpu() - c0) / dt * 100, (table.frameTime + strip.frameTime - m0) * 1000 / Double(max(1, f + g))))
        }
        if only != nil { return 0 }
        motion.level = .full
        func still(_ why: String, _ v: XRayView) { let n = v.framesDrawn; wait(1); check(v.framesDrawn == n, "\(why): \(v.framesDrawn - n) frames in a second") }
        func moving(_ why: String, _ v: XRayView) { let n = v.framesDrawn; wait(1); check(v.framesDrawn - n > 15, "\(why): \(v.framesDrawn - n) frames in a second") }

        s.playing = false; player.showPreview(s); wait(6)
        still("paused, table", table); still("paused, strip", strip)
        s.playing = true; player.showPreview(s); wait(0.5); moving("plays again", table)
        // scrolled away
        if let scroll = table.enclosingScrollView {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 1100)); scroll.reflectScrolledClipView(scroll.contentView); wait(0.4)
            still("scrolled out of sight", table); moving("the strip goes on", strip)
            scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView); wait(0.4)
            moving("scrolled back", table)
        } else { check(false, "no scroll view") }
        scrolling(host, "ribs home")
        window.orderOut(nil); wait(0.5); still("window hidden", table)
        window.orderFrontRegardless(); wait(0.7); moving("window back", table)
        // many quick changes of the track
        for i in 0..<40 {
            table.trackKey = "t\(i)"
            table.setNext((1...4).map { .init(key: "n\(i + $0)", title: "Track \(i + $0)", detail: "Artist, 3:00") })
            wait(0.06)
        }
        wait(2.5)
        check(table.model.films.count == 4, "40 quick changes leave 4 films (\(table.model.films.count))")
        check(Set(table.model.films.map(\.scene)).count == 4, "all four films show different pictures")
        print(bad == 0 ? "OK" : "FAILED: \(bad)")
        return bad == 0 ? 0 : 1
    }
}

private struct TitleSheet: View {
    var body: some View {
        HStack(alignment: .top, spacing: 40) {
            ForEach([448.0, 660], id: \.self) { w in
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(["Night Drive", "Колокола под водой", "夜に駆ける", "Love 🖤", "Supercalifragilisticexpialidocious",
                             "A very long title of a very long song (feat. Somebody Else) [Extended Mix]"], id: \.self) { s in
                        PencilTitle(text: s, size: 92, width: w, key: s.count).frame(width: w + 20, alignment: .leading)
                            .border(Color.blue.opacity(0.15)).frame(height: PencilTitle.height(s, size: 92, width: w)).border(Color.green.opacity(0.4))
                    }
                }
            }
        }
        .padding(40).background(Color(hex: RibsColor.lamp))
    }
}
