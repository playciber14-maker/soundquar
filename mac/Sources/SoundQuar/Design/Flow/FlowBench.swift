#if FLOW_CHECK
import AppKit
import SwiftUI

/// `--bench-flow <folder>` (check builds only): the change of track in an off-screen window of the real interface on made-up data.
/// SQ_BENCH_PRESET=ribs,cute; SQ_BENCH_WHERE=home,card,mini,narrow; SQ_BENCH_PART=pictures|short|load; SQ_BENCH_LEVEL=calm|off; SQ_BENCH_AT=20,50,80; SQ_BENCH_WAVE=0.
@MainActor
enum FlowBench {
    private static func wait(_ s: Double) { XRayBench.wait(s) }

    /// What the window server has for this window, animations included (it is ours, so nobody has to allow it).
    static func shot(_ w: NSWindow, _ file: URL) {
        typealias Shot = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let f = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"), to: Shot?.self),
              let i = f(.null, 8, UInt32(w.windowNumber), 1 | 16)?.takeRetainedValue(),
              let png = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { print("NO PICTURE", file.lastPathComponent); return }
        try? png.write(to: file)
    }

    static func state(_ i: Int, _ position: Double) -> TrackState {
        let t = PreviewFixtures.track(i)
        var s = PreviewFixtures.playing
        s.title = t.title; s.artist = t.artist; s.trackURL = t.permalinkURL
        s.artworkURL = Artwork.sized(t.artworkURL, "t500x500"); s.duration = t.durationMs / 1000; s.position = position; s.playing = true
        return s
    }

    static func run(_ out: String) -> Int32 {
        AppMode.preview = true; XRayView.unseen = true; FlowMotion.forced = .wave
        let env = ProcessInfo.processInfo.environment, app = NSApplication.shared, dir = URL(fileURLWithPath: out, isDirectory: true)
        app.setActivationPolicy(.accessory); app.finishLaunching()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let presets = env["SQ_BENCH_PRESET"]?.split(separator: ",").compactMap { DesignPreset(rawValue: String($0)) } ?? DesignPreset.allCases
        let level = env["SQ_BENCH_LEVEL"].flatMap(EffectsLevel.init(rawValue:)) ?? .full, part = env["SQ_BENCH_PART"] ?? "pictures"
        if level == .off { FlowMotion.forced = .fade }
        let R = PreviewRenderer.self
        R.pulse.start(motion: R.motion, ambience: R.ambience)
        for preset in presets {
            R.theme.preset = preset; R.motion.level = level
            for place in (env["SQ_BENCH_WHERE"] ?? "home").split(separator: ",").map(String.init) {
                var window: NSWindow, player: NowPlayingBridge
                if place == "mini" {
                    player = NowPlayingBridge()
                    window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: MiniPlayer.size), styleMask: [.borderless], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false; window.isOpaque = false; window.backgroundColor = .clear
                    player.showPreview(state(3, 100))
                    window.contentView = NSHostingView(rootView: MiniPlayerWindowView(player: player, theme: R.theme, ambience: R.ambience, mini: MiniPlayer()))
                    window.orderFrontRegardless()
                } else {
                    let w = R.makeWindow(page: .home, size: place == "narrow" ? NSSize(width: 860, height: 560) : NSSize(width: 1200, height: 800), cardOpen: place == "card")
                    (window, player) = (w.0, w.2)
                }
                R.ambience.waveformFor = { page in URL(string: "https://\(PreviewFixtures.host)/wave/\(page.lastPathComponent).json") }
                func show(_ s: TrackState) { player.showPreview(s); R.ambience.update(s) }
                let from = 3, to = 8, seconds = 4.0
                var a = state(from, 0); a.position = a.duration - seconds
                R.ambience.expect(PreviewFixtures.track(to))
                window.animationBehavior = .none
                show(a); wait(2.2)
                func name(_ s: String) -> URL { dir.appendingPathComponent("\(preset.rawValue)-\(place)-\(s).png") }
                switch part {
                case "pictures":
                    shot(window, name("00"))
                    player.flow.take(.began(seconds: seconds, tail: seconds)); show(state(to, 0))
                    for p in (env["SQ_BENCH_AT"] ?? "20,50,80").split(separator: ",").compactMap({ Double($0) }) {
                        player.flow.take(.at(p / 100 * seconds, running: false)); show(state(to, p / 100 * seconds)); wait(p < 30 ? 0.8 : 0.35)
                        shot(window, name(String(format: "%02.0f", p)))
                    }
                    player.flow.take(.ended); wait(0.6)
                    shot(window, name("99"))
                case "short":
                    player.flow.take(.began(seconds: 0, tail: 0)); show(state(to, 0))
                    for i in 0..<8 { wait(0.03); shot(window, name("s\(i)")) }
                default:
                    func load(_ what: String, _ s: Double, _ work: () -> Void) {
                        let c = XRayBench.cpu(), t = CACurrentMediaTime(), end = t + s
                        while CACurrentMediaTime() < end { work(); wait(0.05) }
                        print(String(format: "%@ %@ %@: %.1f%% CPU", preset.rawValue, place, what, (XRayBench.cpu() - c) / (CACurrentMediaTime() - t) * 100))
                    }
                    var tick = 0, s = a; s.position = 40
                    show(s); wait(3)
                    load("playing", 4) { tick += 1; if tick % 10 == 0 { s.position += 0.5; show(s) } }
                    let long = 12.0
                    let wave = env["SQ_BENCH_WAVE"] != "0"                                  // 0: the same change without a wave
                    if wave { player.flow.take(.began(seconds: long, tail: long)) }
                    s = state(to, 0); show(s)
                    let t0 = CACurrentMediaTime()
                    load("change of track, first second", 1) { player.flow.take(.at(CACurrentMediaTime() - t0, running: true)) }
                    load("change of track", 4) { tick += 1; player.flow.take(.at(CACurrentMediaTime() - t0, running: true)); if tick % 10 == 0 { s.position += 0.5; show(s) } }
                }
                window.orderOut(nil); window.contentView = nil; window.close()
            }
        }
        return 0
    }
}
#endif
