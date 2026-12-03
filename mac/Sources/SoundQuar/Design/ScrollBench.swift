import AppKit
import SwiftUI

/// `SoundQuar --bench-scroll`: how smooth the native pages are. Opens each page (made-up data) in a real
/// on-screen window, scrolls it smoothly for a few seconds the way a trackpad would, and counts how often
/// the main thread missed a screen frame. Also measures switching pages. While it runs, the made-up player
/// position moves once a second, like a real playing track. Env: SQ_BENCH_PRESET, SQ_BENCH_PAGE, SQ_BENCH_SECONDS.
@MainActor
enum ScrollBench {
    final class Ticker: NSObject {
        var stamps: [CFTimeInterval] = []
        var onTick: (() -> Void)?
        var ys: [CGFloat] = []
        var y: CGFloat = 0
        @objc func tick(_ link: CADisplayLink) { stamps.append(link.timestamp); ys.append(y); onTick?() }
    }

    static func run() -> Int32 {
        AppMode.preview = true
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let env = ProcessInfo.processInfo.environment
        let seconds = env["SQ_BENCH_SECONDS"].flatMap(Double.init) ?? 4
        let onlyPreset = env["SQ_BENCH_PRESET"].flatMap(DesignPreset.init(rawValue:))
        let onlyPage = env["SQ_BENCH_PAGE"]
        PreviewRenderer.pulse.start(motion: PreviewRenderer.motion, ambience: PreviewRenderer.ambience)
        PreviewRenderer.motion.level = .full
        print("page                 frames  fps   >25ms  >50ms  worst   switch  again")
        for preset in DesignPreset.allCases where onlyPreset == nil || onlyPreset == preset {
            PreviewRenderer.theme.preset = preset
            for p in PreviewRenderer.pages where onlyPage == nil || onlyPage == p.name {
                let (window, host, player, nav) = PreviewRenderer.makeWindow(page: .settings, size: NSSize(width: 1280, height: 800), onScreen: true)
                RunLoop.main.run(until: Date().addingTimeInterval(1.0))
                // page switch: time until the next frame after changing the page
                let t0 = CACurrentMediaTime()
                nav.page = p.page
                host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
                let switchMs = (CACurrentMediaTime() - t0) * 1000
                RunLoop.main.run(until: Date().addingTimeInterval(1.5))   // covers, waveforms, onAppear
                // opening it again (it stays built now)
                nav.page = .settings
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                // the pointer passes over the sidebar item first (stage 20g), unless SQ_BENCH_NOPREP is set
                if env["SQ_BENCH_NOPREP"] == nil {
                    PagePrep.prepare(p.page)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                }
                let t1 = CACurrentMediaTime()
                nav.page = p.page
                host.layoutSubtreeIfNeeded()
                let tLayout = CACurrentMediaTime()
                host.displayIfNeeded()
                let againMs = (CACurrentMediaTime() - t1) * 1000
                if env["SQ_BENCH_VERBOSE"] != nil {
                    print(String(format: "   again: layout %.0fms, display %.0fms", (tLayout - t1) * 1000, (CACurrentMediaTime() - tLayout) * 1000))
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))

                guard let scroll = visibleScrollView(in: host) else { print(preset.rawValue, p.name, "no scroll view"); continue }
                let ticker = Ticker()
                var y: CGFloat = 0, dir: CGFloat = 1
                let maxY = max(0, (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height)
                ticker.onTick = {
                    ScrollActivity.touch()             // as a real wheel / trackpad scroll would
                    y += dir * 14                      // ~840 pt/s at 60 Hz
                    ticker.y = y
                    if y > maxY { y = maxY; dir = -1 } else if y < 0 { y = 0; dir = 1 }
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                var pos = 64.0
                let playerTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                    MainActor.assumeIsolated {
                        if env["SQ_BENCH_NOPLAYER"] != nil { return }
                        pos += 1
                        var s = PreviewFixtures.playing; s.position = pos
                        player.showPreview(s)
                    }
                }
                let link = host.displayLink(target: ticker, selector: #selector(Ticker.tick(_:)))
                link.add(to: .main, forMode: .common)
                RunLoop.main.run(until: Date().addingTimeInterval(seconds))
                link.invalidate(); playerTimer.invalidate()

                let d = zip(ticker.stamps.dropFirst(), ticker.stamps).map { ($0 - $1) * 1000 }
                let total = ticker.stamps.last.map { $0 - (ticker.stamps.first ?? $0) } ?? 0
                let fps = total > 0 ? Double(d.count) / total : 0
                print(String(format: "%-8@ %-11@ %5d  %4.0f  %5d  %5d  %5.0fms %5.0fms %5.0fms",
                             preset.rawValue as NSString, p.name as NSString, d.count, fps,
                             d.filter { $0 > 25 }.count, d.filter { $0 > 50 }.count, d.max() ?? 0, switchMs, againMs))
                if env["SQ_BENCH_VERBOSE"] != nil {
                    let t0 = ticker.stamps.first ?? 0
                    for (i, g) in d.enumerated() where g > 25 {
                        print(String(format: "   hitch %.0fms at t=%.2fs y=%.0f", g, ticker.stamps[i + 1] - t0, ticker.ys[i + 1]))
                    }
                }
                // tear the window down completely, so it does no work while the next page is measured
                window.orderOut(nil)
                window.contentView = nil
                window.close()
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            }
        }
        return 0
    }

}

/// `SQ_BENCH_LIVE=<file>`: the same measurement inside the real app, on the user's real data (real covers,
/// the site under the pages). Only numbers go to the file: no titles, names or addresses. The app quits after.
@MainActor
enum LiveBench {
    static var out: String? { ProcessInfo.processInfo.environment["SQ_BENCH_LIVE"] }

    static func start(_ c: MainWindowController) {
        guard let out else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(25))            // site + page data
            var lines = ["page       visit switchWorst  scrollFrames >25ms >50ms worst  (player ticks: \(c.nowPlaying.state.hasTrack))"]
            // SQ_BENCH_LIVE_PAGES=catalog visits only those pages; SQ_BENCH_LIVE_NOPLAY skips the Play/Pause part
            let only = ProcessInfo.processInfo.environment["SQ_BENCH_LIVE_PAGES"]?.split(separator: ",").map(String.init)
            for (name, page) in [("home", NavigationModel.Page.home), ("library", .library), ("catalog", .catalog), ("history", .history)]
                where only == nil || only!.contains(name) {
                for visit in 1...2 {
                    // away first, so the page is really opened again
                    c.navigation.page = .settings
                    try? await Task.sleep(for: .seconds(1.5))
                    let ticker = ScrollBench.Ticker()
                    let link = c.window.contentView!.displayLink(target: ticker, selector: #selector(ScrollBench.Ticker.tick(_:)))
                    link.add(to: .main, forMode: .common)
                    try? await Task.sleep(for: .milliseconds(200))
                    PagePrep.prepare(page)                      // the pointer passes over the sidebar item first
                    try? await Task.sleep(for: .milliseconds(300))
                    let before = ticker.stamps.count
                    c.navigation.page = page
                    try? await Task.sleep(for: .seconds(1))
                    let sw = gaps(Array(ticker.stamps[max(0, before - 1)...])).max() ?? 0
                    try? await Task.sleep(for: .seconds(2))     // covers
                    // scroll
                    guard let scroll = ScrollBench.visibleScrollView(in: c.window.contentView!) else {
                        lines.append("\(name) \(visit) no scroll view"); link.invalidate(); continue
                    }
                    ticker.stamps = []
                    var y: CGFloat = 0, dir: CGFloat = 1
                    let maxY = max(0, (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height)
                    ticker.onTick = {
                        ScrollActivity.touch()
                        y += dir * 14
                        if y > maxY { y = maxY; dir = -1 } else if y < 0 { y = 0; dir = 1 }
                        scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
                    }
                    for _ in 0..<5 {                            // 5 s, the player position moves once a second
                        try? await Task.sleep(for: .seconds(1))
                        var s = c.nowPlaying.state
                        if s.hasTrack { s.position += 1; c.nowPlaying.showPreview(s) }
                    }
                    link.invalidate()
                    let d = gaps(ticker.stamps)
                    lines.append(String(format: "%-10@ %d    %5.0fms      %5d  %5d %5d %5.0fms", name as NSString, visit, sw,
                                        d.count, d.filter { $0 > 25 }.count, d.filter { $0 > 50 }.count, d.max() ?? 0))
                    scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
                }
            }
            // Response: Play/Pause pressed in the app -> the bar shows the new state (page muted meanwhile).
            if ProcessInfo.processInfo.environment["SQ_BENCH_LIVE_NOPLAY"] != nil {
                lines.append("play/pause response: skipped")
            } else if c.nowPlaying.state.hasTrack {
                c.nowPlaying.benchSilence(true)
                try? await Task.sleep(for: .milliseconds(500))
                var ms: [Double] = []
                for _ in 0..<6 {
                    let was = c.nowPlaying.state.playing
                    let t0 = CACurrentMediaTime()
                    c.nowPlaying.send(.toggle)
                    while c.nowPlaying.state.playing == was && CACurrentMediaTime() - t0 < 3 {
                        try? await Task.sleep(for: .milliseconds(4))
                    }
                    ms.append((CACurrentMediaTime() - t0) * 1000)
                    try? await Task.sleep(for: .milliseconds(1200))
                }
                if c.nowPlaying.state.playing { c.nowPlaying.send(.pause); try? await Task.sleep(for: .seconds(1.5)) }
                c.nowPlaying.benchSilence(false)
                lines.append("play/pause response ms: " + ms.map { String(format: "%.0f", $0) }.joined(separator: " ")
                             + String(format: "  (avg %.0f, worst %.0f)", ms.reduce(0, +) / Double(ms.count), ms.max() ?? 0))
            } else {
                lines.append("play/pause response: no track in the player, not measured")
            }
            var u = mach_task_basic_info(); var n = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / 4)
            _ = withUnsafeMutablePointer(to: &u) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &n) } }
            lines.append(String(format: "memory %.0f MB", Double(u.resident_size) / 1_048_576))
            try? (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    private static func gaps(_ s: [CFTimeInterval]) -> [Double] { zip(s.dropFirst(), s).map { ($0 - $1) * 1000 } }
}

extension ScrollBench {
    /// The biggest scroll view that is actually shown (pages kept in memory but hidden are skipped).
    static func visibleScrollView(in view: NSView) -> NSScrollView? {
        var best: NSScrollView?
        func shown(_ v: NSView) -> Bool {
            var p: NSView? = v
            while let x = p { if x.isHidden || x.alphaValue < 0.5 || (x.layer?.opacity ?? 1) < 0.5 { return false }; p = x.superview }
            return v.visibleRect.width > 100
        }
        func walk(_ v: NSView) {
            if let s = v as? NSScrollView, let doc = s.documentView, doc.bounds.height > s.contentView.bounds.height + 50,
               s.frame.width > (best?.frame.width ?? 0), shown(s) { best = s }
            v.subviews.forEach(walk)
        }
        walk(view)
        return best
    }
}
