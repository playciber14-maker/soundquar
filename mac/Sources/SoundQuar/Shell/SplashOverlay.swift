import AppKit
import AVFoundation

/// The launch screen: the ASCII "hands + SoundQuar" animation plays once over a black window while
/// the app loads underneath, then fades out. A click or any key skips it.
/// It is a video in an AVPlayerLayer, not a GIF: during launch the main thread is busy for about 2 s in
/// 6 s (worst stall 442 ms, 2026-11-28), and a GIF in an NSImageView is advanced by the main thread, so it
/// stuttered. The video is decoded and shown by the system, apart from the main thread.
/// Not shown in benches, previews or when SQ_NO_SPLASH is set.
final class SplashOverlay: NSView {
    static let resource = "splash/hands_logo.mp4"
    private let player: AVPlayer
    private let playerLayer = AVPlayerLayer()
    private var endObserver: Any?
    private var finished = false
    private let poster = CALayer()

    /// The player made at the very start of launch, so the video is loaded by the time the splash shows.
    private static var prepared: AVPlayer?
    private static var enabled: Bool {
        let env = ProcessInfo.processInfo.environment
        return !AppMode.preview && env["SQ_BENCH_LIVE"] == nil && env["SQ_NO_SPLASH"] == nil
    }

    /// Call first thing at launch: starts loading the video in the background.
    static func prepare() {
        guard enabled, prepared == nil, let url = AppResources.url(resource) else { return }
        let p = AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: url)))
        p.isMuted = true
        p.automaticallyWaitsToMinimizeStalling = false       // a local file: start at once
        prepared = p
    }

    /// Puts the splash over the whole window. Returns nil when there is nothing to show.
    /// SwiftUI keeps adding its own subviews to the hosting view (pages, the site), which would cover
    /// a subview of it; so the hosting view is wrapped in a plain container and the splash sits above it.
    @discardableResult
    static func show(in window: NSWindow) -> SplashOverlay? {
        guard enabled, let content = window.contentView,
              let url = AppResources.url(resource) else { return nil }
        let container = NSView(frame: content.frame)
        container.wantsLayer = true
        window.contentView = container
        content.frame = container.bounds
        content.autoresizingMask = [.width, .height]
        container.addSubview(content)
        let v = SplashOverlay(frame: container.bounds, url: url, duration: duration(of: url))
        v.autoresizingMask = [.width, .height]
        container.addSubview(v)
        v.layer?.zPosition = 10_000            // SwiftUI and the site raise some of their layers; stay above all of them
        window.makeFirstResponder(v)
        return v
    }

    /// Length of the animation in seconds.
    static func duration(of url: URL) -> TimeInterval {
        let d = AVURLAsset(url: url).duration
        return d.isNumeric ? d.seconds : 0
    }

    init(frame: NSRect, url: URL, duration: TimeInterval) {
        player = Self.prepared ?? AVPlayer(url: url)
        Self.prepared = nil
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        player.isMuted = true
        player.actionAtItemEnd = .pause               // the last frame stays while the splash fades
        player.preventsDisplaySleepDuringVideoPlayback = false
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        // Until the first video frame is up (the main thread is busy at launch), the same first frame stands
        // still underneath; the video then covers it exactly. The player layer itself stays transparent.
        if let img = AppResources.url("splash/hands_logo_first.png").flatMap(NSImage.init(contentsOf:)) {
            poster.contents = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        poster.contentsGravity = .resizeAspect
        poster.frame = bounds
        layer?.addSublayer(poster)
        playerLayer.backgroundColor = NSColor.clear.cgColor
        playerLayer.frame = bounds
        layer?.addSublayer(playerLayer)
        player.play()
        // Fade out just before the end, timed by the video itself (it may start a moment after the window).
        let end = max(1, duration - 0.15)
        endObserver = player.addBoundaryTimeObserver(forTimes: [NSValue(time: CMTime(seconds: end, preferredTimescale: 600))],
                                                     queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        // Safety net if the video never plays.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 3) { [weak self] in self?.dismiss() }
        if ProcessInfo.processInfo.environment["SQ_SPLASH_PROBE"] != nil { SplashProbe.start(seconds: end) }
        if ProcessInfo.processInfo.environment["SQ_SPLASH_PROBE"] != nil {
            let p = player
            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                FileHandle.standardError.write("SPLASH_START video at 1.0 s of splash: \(p.currentTime().seconds) s\n".data(using: .utf8)!)
            }
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        poster.frame = bounds
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError() }

    // An opaque black sheet: drawn through updateLayer so AppKit never resets the colour.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.isOpaque = true
    }
    override var isOpaque: Bool { true }

    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { dismiss() }
    override func keyDown(with event: NSEvent) { dismiss() }
    override func scrollWheel(with event: NSEvent) {}           // the page underneath does not scroll
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    func dismiss() {
        guard !finished else { return }
        finished = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.45
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if let o = self.endObserver { self.player.removeTimeObserver(o); self.endObserver = nil }
                self.player.pause()
                self.playerLayer.player = nil
                self.removeFromSuperview()
            }
        })
    }
}

/// SQ_SPLASH_PROBE=1: while the splash plays, how long the main thread went without running (numbers only).
@MainActor
enum SplashProbe {
    static func start(seconds: TimeInterval) {
        var last = CACurrentMediaTime(), gaps: [Double] = []
        let t0 = last
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { t in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                gaps.append((now - last) * 1000); last = now
                if now - t0 > seconds {
                    t.invalidate()
                    let big = gaps.filter { $0 > 34 }
                    FileHandle.standardError.write(String(format: "SPLASH_PROBE samples=%d >34ms=%d >100ms=%d worst=%.0fms lost=%.0fms\n",
                        gaps.count, big.count, gaps.filter { $0 > 100 }.count, gaps.max() ?? 0, big.reduce(0, +)).data(using: .utf8)!)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
}
