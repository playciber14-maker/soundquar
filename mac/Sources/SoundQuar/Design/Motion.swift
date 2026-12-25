import AppKit
import Combine
import SwiftUI

/// How much the background moves (Settings → Эффекты).
enum EffectsLevel: String, CaseIterable, Identifiable {
    case full, calm, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .full: return "Полные"
        case .calm: return "Спокойные"
        case .off: return "Выкл."
        }
    }
}

/// Decides whether animations run: the user's level, the system's "Reduce motion", and whether the
/// window can be seen at all (hidden, minimised or fully covered windows do not animate).
@MainActor
final class MotionGate: ObservableObject {
    @Published var level: EffectsLevel {
        didSet { if !AppMode.preview { UserDefaults.standard.set(level.rawValue, forKey: "effectsLevel") } }
    }
    @Published private(set) var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    @Published private(set) var windowVisible = true

    private var observers: [NSObjectProtocol] = []
    /// The app's gate, for views that no SwiftUI environment reaches (the X-ray views).
    private(set) static weak var current: MotionGate?

    init() {
        defer { Self.current = self }
        level = UserDefaults.standard.string(forKey: "effectsLevel").flatMap(EffectsLevel.init(rawValue:)) ?? .full
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
            })
    }

    /// Follow a window's visibility (occlusion covers hidden, minimised and covered windows).
    func watch(_ window: NSWindow) {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self, weak window] _ in
            Task { @MainActor in self?.windowVisible = window?.occlusionState.contains(.visible) ?? false }
        })
    }

    /// Animations play (otherwise one still frame is drawn).
    var running: Bool { level != .off && !reduceMotion && windowVisible }
    /// Lighter effects: fewer particles, no flying creatures.
    var calm: Bool { level == .calm }
}

/// What the background and glows react to: the colour of the playing track's cover and its waveform.
@MainActor
final class Ambience: ObservableObject {
    @Published private(set) var tint: Color?
    @Published private(set) var bars: [Double] = []
    /// Cover of the playing track (gothic shows it in colour while every other cover is black and white).
    @Published private(set) var playingArtwork: URL?
    /// Its page ("На рёбрах" lights the record of exactly this track, not of every track with the same cover).
    @Published private(set) var playingPage: URL?

    /// Finds the waveform address of a track page (from data already loaded, else by asking the site).
    var waveformFor: ((URL) async -> URL?)?

    private var trackURL: URL?
    private var artworkURL: URL?
    private var expected: [URL: URL] = [:]           // page of a track that comes next: its waveform
    private var sub: AnyCancellable?
    // Player position is reported once a second; between reports it is estimated from the clock.
    private var position: Double = 0
    private var duration: Double = 0
    private var playing = false
    private var reportedAt = Date()

    func follow(_ player: NowPlayingBridge) {
        sub = player.stateChanges.sink { [weak self] s in self?.update(s) }
    }

    func update(_ s: TrackState) {
        position = s.position; duration = s.duration; playing = s.playing; reportedAt = Date()
        if s.artworkURL != artworkURL {
            artworkURL = s.artworkURL
            playingArtwork = s.artworkURL
            let url = s.artworkURL
            Task { let c = await ArtworkTint.color(url); if self.artworkURL == url { self.tint = c } }
        }
        if s.trackURL != trackURL {
            trackURL = s.trackURL
            playingPage = s.trackURL
            bars = []
            guard let page = s.trackURL else { return }
            Task {
                var wave = self.expected[page]
                if wave == nil { wave = await self.waveformFor?(page) }
                let b = await Waveform.load(wave, bars: 120)
                if self.trackURL == page { self.bars = b }
            }
        }
    }

    /// This track comes next: its cover, colour and waveform are fetched now, so that the change to it has its pictures at once.
    func expect(_ t: Track) {
        let big = Artwork.sized(t.artworkURL, "t500x500")
        ImageCache.shared.prefetch([big, Artwork.sized(big, "t200x200")])
        if expected.count > 20 { expected = [:] }
        if let page = t.permalinkURL { expected[page] = t.waveformURL }
        Task(priority: .utility) {
            _ = await ArtworkTint.color(big)
            _ = await Waveform.load(t.waveformURL, bars: 120)
        }
    }

    /// Loudness of the playing track right now, 0...1 (0.3 when unknown, 0 when paused).
    func level(at date: Date = Date()) -> Double {
        guard playing else { return 0 }
        guard !bars.isEmpty, duration > 0 else { return 0.3 }
        let pos = position + date.timeIntervalSince(reportedAt)
        return Self.level(bars: bars, fraction: pos / duration)
    }

    /// The waveform value at a point of the track (0...1 of its length), smoothed over neighbours.
    nonisolated static func level(bars: [Double], fraction: Double) -> Double {
        guard !bars.isEmpty else { return 0 }
        let f = min(1, max(0, fraction)) * Double(bars.count - 1)
        let i = Int(f), j = min(bars.count - 1, i + 1), k = f - Double(i)
        return bars[i] * (1 - k) + bars[j] * k
    }
}

/// The average colour of a cover, made a bit more vivid; remembered per address.
enum ArtworkTint {
    @MainActor private static var cache: [URL: Color] = [:]

    @MainActor
    static func color(_ url: URL?) async -> Color? {
        guard let url else { return nil }
        if let c = cache[url] { return c }
        let image: NSImage?
        if AppMode.preview, url.host == PreviewFixtures.host {
            image = PreviewFixtures.cover(url)
        } else if url.host?.hasSuffix("sndcdn.com") == true, let (data, _) = try? await Net.data(from: url) {
            image = NSImage(data: data)
        } else { image = nil }
        guard let image, let c = average(image) else { return nil }
        cache[url] = c
        return c
    }

    /// Average of the image drawn into 8×8 pixels, saturation raised and brightness kept visible.
    static func average(_ image: NSImage) -> Color? {
        let n = 8
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        var r = 0.0, g = 0.0, b = 0.0
        for x in 0..<n { for y in 0..<n {
            guard let c = rep.colorAt(x: x, y: y) else { continue }
            r += c.redComponent; g += c.greenComponent; b += c.blueComponent
        } }
        let k = Double(n * n)
        let avg = NSColor(deviceRed: r / k, green: g / k, blue: b / k, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        avg.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return Color(hue: h, saturation: min(1, s * 1.35 + 0.1), brightness: max(0.55, v))
    }
}

/// The music level for glows, refreshed 10 times a second while something plays and the window is
/// visible (otherwise it sits still and costs nothing but an idle timer tick).
@MainActor
final class PulseClock: ObservableObject {
    @Published private(set) var level: Double = 0.35
    private var timer: Timer?

    func start(motion: MotionGate, ambience: Ambience) {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self, weak motion, weak ambience] _ in
            MainActor.assumeIsolated {
                guard let self, let motion, let ambience else { return }
                let v = motion.running ? ambience.level() : 0.35
                if abs(v - self.level) > 0.01 { self.level = v }
            }
        }
    }
}

/// A glow that breathes with the music: brighter on loud parts of the playing track.
/// Drawn as a Core Animation layer behind the view; only its opacity changes (the system animates it),
/// so the view itself is never redrawn for the glow.
struct PulseGlow: ViewModifier {
    // Read from the environment without observing it: the halo follows the clock itself, so SwiftUI
    // does not redraw anything 10 times a second (2026-11-27).
    @Environment(\.pulseClock) private var pulse
    var color: Color
    var radius: CGFloat = 22

    func body(content: Content) -> some View {
        if SQDesign.look == .ribs || SQDesign.plain { content }        // a light table and a flat colour have no neon: nothing glows around the buttons
        else { content.background(GlowHalo(color: NSColor(color), radius: radius, clock: pulse).padding(-radius)) }
    }
}

private struct PulseClockKey: EnvironmentKey { static let defaultValue: PulseClock? = nil }
extension EnvironmentValues {
    /// The music-level clock, handed to the views that follow it by themselves (glows, live background).
    var pulseClock: PulseClock? {
        get { self[PulseClockKey.self] }
        set { self[PulseClockKey.self] = newValue }
    }
}

/// A soft radial halo whose brightness follows `level` (0...1).
struct GlowHalo: NSViewRepresentable {
    var color: NSColor
    var radius: CGFloat
    var clock: PulseClock?

    final class HaloView: NSView {
        let g = CAGradientLayer()
        private var sub: AnyCancellable?
        private weak var clock: PulseClock?
        func follow(_ c: PulseClock?) {
            guard c !== clock else { return }
            clock = c
            sub = c?.$level.sink { [weak self] level in
                CATransaction.begin(); CATransaction.setAnimationDuration(0.12)
                self?.g.opacity = Float(0.25 + 0.6 * level)
                CATransaction.commit()
            }
            if c == nil { g.opacity = Float(0.25 + 0.6 * 0.35) }
        }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            g.type = .radial
            g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
            g.locations = [0, 0.55, 1]
            layer?.addSublayer(g)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            g.frame = bounds
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> HaloView { HaloView() }

    func updateNSView(_ v: HaloView, context: Context) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        v.g.colors = [color.withAlphaComponent(0.85).cgColor, color.withAlphaComponent(0.35).cgColor, color.withAlphaComponent(0).cgColor]
        CATransaction.commit()
        v.follow(clock)
    }
}

extension View {
    /// A glow around the view that pulses with the playing track.
    func pulseGlow(_ color: Color, radius: CGFloat = 22) -> some View { modifier(PulseGlow(color: color, radius: radius)) }
    /// A still soft glow.
    func softGlow(_ color: Color, radius: CGFloat = 16, opacity: Double = 0.5) -> some View {
        shadow(color: color.opacity(opacity), radius: radius).shadow(color: color.opacity(opacity * 0.5), radius: radius * 0.3)
    }
}

/// A part of a view that redraws often (every second while a track plays) hosted in its own SwiftUI
/// layout root. Without it every change re-ran the layout of the whole page around it: about 40 ms on
/// Home, which made scrolling stutter once a second (2026-11-27). Give it a fixed frame from outside;
/// environment objects do not reach inside, so the content must not need them.
struct LayoutIsland<Content: View>: NSViewRepresentable {
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []               // its size comes from outside, changes inside never resize the page
        return host
    }
    func updateNSView(_ host: NSHostingView<Content>, context: Context) { host.rootView = content }
}

/// A native page in its own hosting view. While hidden it gets the newest page description but does not
/// apply it (`rootView` is set only when shown) and the view is hidden, so nothing in it is laid out or
/// drawn; shown again it fades in.
/// Stage 20g: hovering a sidebar item asks its hidden page to catch up while the pointer is on its way,
/// so the click itself only has to show it (the catch-up of a big page took 25-70 ms).
@MainActor
enum PagePrep {
    static let requests = PassthroughSubject<NavigationModel.Page, Never>()
    static func prepare(_ p: NavigationModel.Page) { requests.send(p) }
}

struct PageHost<Content: View>: NSViewRepresentable {
    let page: NavigationModel.Page
    let visible: Bool
    let content: Content

    final class Host: NSView {
        var hosting: NSHostingView<Content>?
        var wasVisible = false
        var latest: Content?            // the newest content, kept while hidden
        var prepared = false            // brought up to date by a hover while hidden
        var prepSub: AnyCancellable?
        override var isFlipped: Bool { true }
        override func layout() {
            super.layout()
            hosting?.frame = bounds
        }
        /// A hidden page takes no clicks or hovers (its view stays in place, transparent).
        override func hitTest(_ point: NSPoint) -> NSView? { wasVisible ? super.hitTest(point) : nil }
        override func isAccessibilityElement() -> Bool { false }
        override func accessibilityChildren() -> [Any]? { wasVisible ? super.accessibilityChildren() : [] }
    }

    func makeNSView(context: Context) -> Host {
        let host = Host()
        host.wantsLayer = true
        let h = NSHostingView(rootView: content)
        h.sizingOptions = []
        h.autoresizingMask = [.width, .height]
        host.addSubview(h)
        host.hosting = h
        host.wasVisible = visible
        host.isHidden = !visible
        let page = self.page
        host.prepSub = PagePrep.requests.filter { $0 == page }.sink { [weak host] _ in
            guard let host, !host.wasVisible, !host.prepared, let c = host.latest else { return }
            host.prepared = true
            host.hosting?.rootView = c
        }
        return host
    }

    func updateNSView(_ host: Host, context: Context) {
        guard let h = host.hosting else { return }
        host.latest = content
        if visible {
            if !host.wasVisible && host.prepared {
                // Already caught up on hover: just show it; anything newer is applied after the fade.
                let c = content
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak host] in
                    guard let host, host.wasVisible else { return }
                    host.hosting?.rootView = c
                }
            } else {
                h.rootView = content
            }
            host.prepared = false
            if !host.wasVisible {
                host.isHidden = false
                host.alphaValue = 0
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    host.animator().alphaValue = 1
                }
            }
        } else if host.wasVisible {
            // Hidden, not just transparent: a transparent page kept its glows and waveform animating
            // behind the shown one and halved the frame rate of Catalog on real data (stage 20).
            host.isHidden = true
        }
        host.wasVisible = visible
    }
}

/// Stage 20: while a page scrolls, items passing under a still pointer do not light up. Each hover effect
/// (play button, colour cover, highlight) re-laid out the page, and scrolling Catalog with the pointer over
/// it dropped to 30 frames/s on real data. A hover that starts during scrolling is ignored; leaving still counts.
@MainActor
enum ScrollActivity {
    private static var until: CFTimeInterval = 0
    private static var monitor: Any?
    static var active: Bool { CACurrentMediaTime() < until }
    static func touch() { until = CACurrentMediaTime() + 0.25 }
    /// Wheel and trackpad scrolling, momentum included, marks the app as scrolling.
    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in touch(); return e }
    }
}

extension View {
    /// `onHover` for things inside a scrolling page: ignores the pointer "entering" while the page scrolls.
    func pageHover(_ action: @escaping (Bool) -> Void) -> some View {
        onHover { h in
            if h && ScrollActivity.active { return }
            action(h)
        }
    }
}
