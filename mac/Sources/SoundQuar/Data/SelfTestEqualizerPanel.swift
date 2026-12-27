import AppKit
import SwiftUI

/// The equalizer's panel (0.16.0): where the sliders are, the mouse on them, the keys, what gives way to what.
extension SelfTest {
    @MainActor static func boardCheck() {
        let plan = BoardPlan(size: CGSize(width: 410, height: 240))
        check((-24...24).allSatisfy { abs(plan.gain(plan.y(Double($0) / 2)) - Double($0) / 2) < 1e-9 }, "eq board: a place and a value, there and back")
        check(plan.y(12) == BoardPlan.edge && plan.y(-12) == 240 - BoardPlan.edge && plan.y(0) == 120, "eq board: the ends and the middle")
        check(Equalizer.bands.indices.allSatisfy { abs(plan.x(hz: Equalizer.bands[$0]) - plan.x($0)) < 0.01 }, "eq board: a column for each octave")
        var worst: CGFloat = 0
        for g in Equalizer.ready.map(\.gains) + [[0, 0, 0, 0, 9, 0, 0, 0, 0, 0], [5, 11, 3, 3, -1, 0, 1, 2, -4, 2]] {
            let line = plan.curve(g, step: 1)
            for i in g.indices {
                let x = plan.x(i), k = line.lastIndex { $0.x <= x } ?? 0, a = line[k], b = line[min(k + 1, line.count - 1)]
                let y = a.y + (b.y - a.y) * (b.x > a.x ? (x - a.x) / (b.x - a.x) : 0)
                worst = max(worst, abs(y - plan.y(g[i])))
            }
        }
        check(worst < 1.6, "eq board: the line goes through every handle (off by \(worst) pt at most)")
        check(plan.curve([0, 0, 0, 0, 0, 0, 0, 0, 0, 0]).allSatisfy { $0.y == 120 }, "eq board: all at 0 is a straight line")
        check(Gains(v: [1, 2]) + .zero == Gains(v: [1, 2]) && Gains.zero - Gains(v: [3]) == Gains(v: [-3]) && Gains(v: [3, 4]).magnitudeSquared == 25, "eq board: the numbers of a glide")
        check([0, 5, -1.5, 12].map(EqualizerBoard.text) == ["0", "+5", "−1,5", "+12"], "eq board: how a value is written")
        check(EqualizerBoard.spoken(0) == "31 Гц" && EqualizerBoard.spoken(9) == "16 кГц", "eq board: how a band is called")
        // the hand (a pretend mouse does not reach SwiftUI in the checks; the real one was tried in the app)
        let far = BoardHand(band: 2, at: plan.y(6), gain: 0, clicks: 1, plan: plan)
        check(abs(far.value(plan.y(6), plan: plan) - 6) < 1e-9, "eq hand: a press in a column takes its slider there")
        let near = BoardHand(band: 2, at: plan.y(6) + 7, gain: 6, clicks: 1, plan: plan)
        check(abs(near.value(plan.y(6) + 7, plan: plan) - 6) < 1e-9 && abs(near.value(plan.y(-4) + 7, plan: plan) + 4) < 1e-9, "eq hand: a handle taken off its middle does not jump and goes with the hand")
        check(near.value(-500, plan: plan) == 12 && near.value(900, plan: plan) == -12, "eq hand: past the edge it stays at the end")
        check(far.value(plan.y(0.3), plan: plan) == 0 && far.value(plan.y(0.5), plan: plan) != 0, "eq hand: it holds on to 0")
        let twice = BoardHand(band: 2, at: plan.y(6), gain: 6, clicks: 2, plan: plan)
        check(twice.value(plan.y(6), plan: plan) == 0 && twice.value(plan.y(9), plan: plan) == 0, "eq hand: two presses put it to 0, a trembling hand does not take it away")
        let t0 = CACurrentMediaTime()
        for i in 0..<100 { _ = plan.curve([Double(i % 24) / 2, 5, 3, 0, -1, 0, 1, 2, 2, 2]) }
        check((CACurrentMediaTime() - t0) / 100 < 0.012, "eq board: the line is worked out well within a frame (\(String(format: "%.2f", (CACurrentMediaTime() - t0) * 10)) ms)")
    }

    @MainActor static func panelCheck() {
        let was = AppMode.preview, preset = SQDesign.preset
        AppMode.preview = true
        defer { AppMode.preview = was; SQDesign.preset = preset }
        // what gives way to what
        let p = NowPlayingBridge(); p.showPreview(PreviewFixtures.playing)
        p.toggleQueue(); p.toggleEqualizer()
        check(p.presence.equalizerOpen && !p.presence.queueOpen, "eq panel: it takes the queue's place")
        p.toggleQueue()
        check(!p.presence.equalizerOpen && p.presence.queueOpen, "eq panel: and the queue takes its")
        p.openEqualizer(); p.openEqualizer()
        check(p.presence.equalizerOpen, "eq panel: from Settings it only opens")

        for look in [DesignPreset.black, .ribs, .cute] {
            PreviewRenderer.theme.preset = look
            let (window, host, player, _) = PreviewRenderer.makeWindow(page: .home, size: NSSize(width: 1200, height: 800), big: look == .black ? "now" : nil)
            defer { window.orderOut(nil); window.close() }
            player.toggleEqualizer()
            pump(1.4) { false }
            // Esc: the panel first, then what is under it
            if look == .black, let now = PreviewRenderer.lastNow {
                check(now.key(53, plain: true) && !player.presence.equalizerOpen && now.phase != .closing, "eq panel: Esc over the big screen closes the panel only")
                player.toggleEqualizer()
                check(!now.key(124, plain: true), "eq panel: the arrows are for the sliders while it is open")
                player.toggleEqualizer()
                check(now.key(53, plain: true) && now.phase != .open, "eq panel: the next Esc closes the big screen")
            } else {
                let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
                _ = host.performKeyEquivalent(with: e)
                pump(0.3) { false }
                check(!player.presence.equalizerOpen, "eq panel (\(look)): Esc closes it")
            }
        }
    }
}
