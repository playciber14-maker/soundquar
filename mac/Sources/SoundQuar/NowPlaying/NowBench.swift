#if FLOW_CHECK
import AppKit
import SwiftUI

/// `--bench-now <folder>` (check builds only): the big screen in an off-screen window of the real interface on made-up data.
/// SQ_BENCH_PRESET=black,white,gray; SQ_BENCH_PART=open|words|change|load|home; SQ_BENCH_SIZE=1180x780; SQ_BENCH_LEVEL=calm|off.
@MainActor
enum NowBench {
    private static func wait(_ s: Double) { XRayBench.wait(s) }

    static func run(_ out: String) -> Int32 {
        let onScreen = ProcessInfo.processInfo.environment["SQ_BENCH_SCREEN"] != nil          // a real place on the screen: the display's own frames
        AppMode.preview = true; XRayView.unseen = !onScreen
        let env = ProcessInfo.processInfo.environment, app = NSApplication.shared, dir = URL(fileURLWithPath: out, isDirectory: true)
        app.setActivationPolicy(.accessory); app.finishLaunching()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let part = env["SQ_BENCH_PART"] ?? "open", R = PreviewRenderer.self
        let s = env["SQ_BENCH_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? [], size = s.count == 2 ? NSSize(width: s[0], height: s[1]) : NSSize(width: 1180, height: 780)
        R.pulse.start(motion: R.motion, ambience: R.ambience)
        for preset in env["SQ_BENCH_PRESET"]?.split(separator: ",").compactMap({ DesignPreset(rawValue: String($0)) }) ?? [.black, .white, .gray] {
            R.theme.preset = preset; R.motion.level = env["SQ_BENCH_LEVEL"].flatMap(EffectsLevel.init(rawValue:)) ?? .full
            let (window, _, player, _) = R.makeWindow(page: .home, size: size, onScreen: onScreen)
            let now = R.lastNow!
            window.animationBehavior = .none
            var up = PreviewFixtures.queue.upcoming
            player.queue.showPreview(current: PreviewFixtures.queue.current, upcoming: up, repeatMode: .off)
            var st = FlowBench.state(0, 40)
            func show(_ position: Double) { st.position = position; player.showPreview(st) }
            func name(_ s: String) -> URL { dir.appendingPathComponent("\(preset.rawValue)-\(s).png") }
            /// Plays for some seconds as the player does: news twice a second.
            func play(_ seconds: Double, _ each: () -> Void = {}) {
                let t0 = CACurrentMediaTime(), from = st.position; var next = 0.0
                while CACurrentMediaTime() - t0 < seconds { let d = CACurrentMediaTime() - t0; if d >= next { show(from + d); next += 0.5 }; each(); wait(0.02) }
            }
            func load(_ what: String, _ seconds: Double, _ work: () -> Void) {
                func system() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6 }
                let c = XRayBench.cpu(), y = system(), t = CACurrentMediaTime(), n = now.tape?.framesDrawn ?? 0, f = now.tape?.frameTime ?? 0
                work()
                let d = CACurrentMediaTime() - t, k = (now.tape?.framesDrawn ?? 0) - n
                print(String(format: "%@ %@: %.1f%% CPU (%.1f%% the system's), %.1f frames a second, %.2f ms a frame", preset.rawValue, what, (XRayBench.cpu() - c) / d * 100, (system() - y) / d * 100, Double(k) / d, k > 0 ? ((now.tape?.frameTime ?? 0) - f) / Double(k) * 1000 : 0))
            }
            show(40); wait(1.6)
            switch part {
            case "open":
                FlowBench.shot(window, name("open-0"))
                now.open(); now.lyrics.showPreview(.ready(.timed(PreviewFixtures.words)))
                for i in 1...7 { wait(0.045); FlowBench.shot(window, name("open-\(i)")) }
                wait(0.8); FlowBench.shot(window, name("open-8"))
                now.close()
                for i in 1...5 { wait(0.04); FlowBench.shot(window, name("shut-\(i)")) }
                wait(0.6); FlowBench.shot(window, name("shut-6"))
                print(preset.rawValue, "closed:", now.phase == .closed)
            case "words":
                now.open(); wait(0.9); FlowBench.shot(window, name("ask"))
                now.lyrics.showPreview(.ready(.timed(PreviewFixtures.words)))
                wait(0.12); FlowBench.shot(window, name("words-0")); wait(0.15); FlowBench.shot(window, name("words-1"))
                play(1.2); FlowBench.shot(window, name("words-2"))
                now.tape?.go(to: 58); show(58); wait(0.05); FlowBench.shot(window, name("jump-0")); play(0.8); FlowBench.shot(window, name("jump-1"))
                now.tab = .queue; play(0.6); FlowBench.shot(window, name("queue"))
            case "change":
                now.open(); now.lyrics.showPreview(.ready(.timed(PreviewFixtures.words))); play(1.2)
                let next = up.removeFirst()
                player.queue.showPreview(current: next, upcoming: up, repeatMode: .off)
                st = FlowBench.state(7, 0); player.showPreview(st)
                for i in 0..<9 { wait(0.07); FlowBench.shot(window, name("change-\(i)")) }
                now.lyrics.showPreview(.none); play(0.9); FlowBench.shot(window, name("change-9"))
            case "live":                      // the real base of words; only numbers are printed
                for (title, user, d) in [("Yesterday", "The Beatles", 125.0), ("Группа крови", "Кино", 285), ("zzqx no such song", "nobody at all", 200)] {
                    var got: String?
                    Task { do { let l = try await LyricsClient().lyrics(title: title, user: user, credit: nil, duration: d)
                        switch l { case .timed(let x): got = "\(x.count) lines with seconds, \(x.first?.t ?? 0)…\(x.last?.t ?? 0) s"; case .loose(let x): got = "\(x.count) lines"; case nil: got = "none" } } catch { got = "\(error)" } }
                    while got == nil { wait(0.1) }
                    print("LRCLIB:", title, "->", got!)
                }
            case "home":
                load("Home", 6) { play(6) }
            default:
                now.open(); now.lyrics.showPreview(.none); play(2)
                load("sound only", 6) { play(6) }
                now.lyrics.showPreview(.ready(.timed(PreviewFixtures.words))); play(1.5)
                load("words", 6) { play(6) }
                st.playing = false; show(st.position); wait(1.5)
                load("paused", 4) { wait(4) }
            }
            window.orderOut(nil); window.contentView = nil; window.close()
        }
        return 0
    }
}
#endif
