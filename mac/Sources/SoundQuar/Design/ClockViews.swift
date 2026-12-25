import AppKit
import Combine
import SwiftUI

// Views that follow the playing position (it changes every second) drawn by AppKit and subscribed to the
// clock directly, so SwiftUI never re-lays out the page around them. Inside a scrolling page this was the
// one way that kept both the once-a-second update and scrolling free of stutter (2026-11-27):
// a SwiftUI view observing the clock re-laid out all of Home (~40 ms), and a nested hosting view
// re-laid out on every scroll frame.

/// The track's waveform with the played part in the accent colour; click to seek (when `live`).
/// Drawn by `SmoothWaveView`: the played part slides smoothly between the once-a-second reports (stage 20c).
struct ClockWaveform: NSViewRepresentable {
    let clock: PlaybackClock
    let flow: TrackFlow
    let live: Bool
    let bars: [Double]
    let accent: Color
    var onSeek: (Double) -> Void

    func makeNSView(context: Context) -> SmoothWaveView {
        let v = SmoothWaveView()
        v.style = .hero
        v.dragToSeek = false
        v.bind(clock); v.bind(flow)
        return v
    }

    func updateNSView(_ v: SmoothWaveView, context: Context) {
        v.bars = bars
        v.live = live
        v.accent = NSColor(accent)
        v.rest = NSColor(Palette.ink.opacity(0.32))
        v.round = SQDesign.look == .classic || SQDesign.look == .y2k
        v.onSeek = onSeek
    }
}

/// "1:04 / 2:30": the playing position (when `live`) or 0 and the track's own length.
struct ClockLabel: NSViewRepresentable {
    let clock: PlaybackClock
    let live: Bool
    let staticDuration: Double
    var size: CGFloat = 13
    var color: Color = Palette.textMuted

    func makeNSView(context: Context) -> LabelView {
        let v = LabelView()
        v.bind(clock)
        return v
    }

    func updateNSView(_ v: LabelView, context: Context) {
        v.live = live
        v.staticDuration = staticDuration
        v.font = NSFont(name: SQDesign.look == .ribs ? "Fira Sans Condensed" : "Menlo", size: SQDesign.look == .ribs ? size * 1.18 : size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        v.textColor = NSColor(color)
        v.refresh()
    }

    /// Draws its text itself: a text field asks the window to lay out again whenever its text changes,
    /// which re-laid out all of Home once a second (2026-11-27).
    final class LabelView: NSView {
        var live = false
        var staticDuration = 0.0
        var font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        var textColor = NSColor.gray
        private var position = 0.0, duration = 0.0
        private var text = ""
        private var sub: AnyCancellable?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }

        func bind(_ clock: PlaybackClock) {
            sub = clock.$position.combineLatest(clock.$duration).sink { [weak self] p, d in
                self?.position = p; self?.duration = d; self?.refresh()
            }
        }

        func refresh() {
            let t = "\(Clock.format(live ? position : 0)) / \(Clock.format(live ? duration : staticDuration))"
            if t != text { text = t; needsDisplay = true }
        }

        override func draw(_ dirtyRect: NSRect) {
            let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: textColor])
            let h = str.size().height
            str.draw(at: NSPoint(x: 0, y: (bounds.height - h) / 2))
        }
    }
}
