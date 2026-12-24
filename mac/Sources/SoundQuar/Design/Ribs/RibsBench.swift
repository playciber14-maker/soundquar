import AppKit
import SwiftUI

/// `--bench-pages`: the pages of a theme in an off-screen window on made-up data: what moves on them and when it stops, the load
/// without touching anything, the work of one step of scrolling. SQ_BENCH_PAGES=catalog,history, SQ_BENCH_PRESET=gothic,
/// SQ_BENCH_PART=load|scroll|motion|voice, SQ_BENCH_SILENT=1: nothing plays, SQ_BENCH_OUT=folder for pictures of the motion.
@MainActor
enum RibsBench {
    static func moving(_ v: NSView) -> [MovingView] { (v as? MovingView).map { [$0] } ?? v.subviews.flatMap(moving) }
    private static var bad = 0
    private static func check(_ ok: Bool, _ s: String) { print(ok ? "ok    " : "WRONG ", s); if !ok { bad += 1 } }
    private static func wait(_ s: Double) { XRayBench.wait(s) }

    static func run() -> Int32 {
        AppMode.preview = true; XRayView.unseen = true
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory); app.finishLaunching()
        let env = ProcessInfo.processInfo.environment, part = env["SQ_BENCH_PART"]
        let preset = env["SQ_BENCH_PRESET"].flatMap(DesignPreset.init(rawValue:)) ?? .ribs, motion = PreviewRenderer.motion
        let only = env["SQ_BENCH_PAGES"]?.split(separator: ",").map(String.init)
        for p in PreviewRenderer.pages where only?.contains(p.name) ?? (p.name != "home") {
            PreviewRenderer.theme.preset = preset; motion.level = .full
            let (window, host, player, nav) = PreviewRenderer.makeWindow(page: p.page, size: NSSize(width: 1440, height: 900))
            var s = PreviewFixtures.playing
            if env["SQ_BENCH_SILENT"] != nil { s.playing = false; player.showPreview(s) }
            let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { if s.playing { s.position += 1 }; player.showPreview(s) } }
            defer { timer.invalidate(); window.orderOut(nil); window.contentView = nil; window.close() }
            wait(1.6)
            if part == nil || part == "motion", preset == .ribs { motionOf(p.name, host, motion, nav, p.page, pause: { s.playing = $0; player.showPreview(s) }, out: env["SQ_BENCH_OUT"]) }
            if part == nil || part == "load" {
                wait(2)
                let c0 = XRayBench.cpu(), t0 = CACurrentMediaTime()
                wait(env["SQ_BENCH_SECONDS"].flatMap(Double.init) ?? 5)
                print(String(format: "%@ %@: %.1f%% CPU", preset.rawValue, p.name, (XRayBench.cpu() - c0) / (CACurrentMediaTime() - t0) * 100))
            }
            if part == "voice" { voice(p.name, window) }
            if part == nil || part == "scroll" { XRayBench.scrolling(host, "\(preset.rawValue) \(p.name)") }
        }
        print(bad == 0 ? "OK" : "FAILED: \(bad)")
        return bad == 0 ? 0 : 1
    }

    /// What VoiceOver finds on the page: every button with its name; one without a name is a mistake. Asks this very process the way
    /// VoiceOver does (SwiftUI makes its tree only when it is asked from there).
    private static func voice(_ name: String, _ window: NSWindow) {
        var found: [(String, String, Bool)] = [], seen = 0
        func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 60, seen < 4000 else { return }
            seen += 1
            let r = get(e, kAXRoleAttribute) as? String ?? ""
            if ["AXButton", "AXRadioButton", "AXCheckBox", "AXSlider", "AXTextField", "AXLink", "AXPopUpButton"].contains(r) {
                let sub = get(e, kAXSubroleAttribute) as? String ?? ""
                if ["AXIncrementArrow", "AXDecrementArrow", "AXIncrementPage", "AXDecrementPage"].contains(sub) { return }      // the scroll bar's own
                let l = [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute].compactMap { get(e, $0) as? String }.first { !$0.isEmpty } ?? ""
                found.append((r, l, get(e, kAXSelectedAttribute) as? Bool ?? false))
            }
            for c in get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, depth + 1) }
        }
        let app = AXUIElementCreateApplication(getpid())
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue); wait(0.5)
        // the window takes a moment to appear in the list
        var list: [AXUIElement] = []
        for _ in 0..<20 { list = get(app, kAXWindowsAttribute) as? [AXUIElement] ?? []; if list.isEmpty { wait(0.25) } else { break } }
        list.forEach { walk($0, 0) }
        print(name, "controls:", found.count, "of", seen)
        for f in found { print("  ", f.0, f.2 ? "[on]" : "", f.1.isEmpty ? "NO NAME" : f.1) }
        check(!found.isEmpty && found.allSatisfy { !$0.1.isEmpty }, "\(name): every control has a name")
        check(!found.dropFirst(22).contains { $0.1.contains(".") && $0.1.allSatisfy(\.isASCII) && !$0.1.contains(" ") }, "\(name): no picture names instead of words")      // the first 22 are the frame of the window
    }

    private static func motionOf(_ name: String, _ host: NSView, _ motion: MotionGate, _ nav: NavigationModel, _ page: NavigationModel.Page, pause: (Bool) -> Void, out: String?) {
        let all = moving(host)
        print(name, "moving views:", all.count)
        if let out, let v = all.first {
            for i in 0..<8 { picture(v, "\(out)/\(name)-\(i).png"); wait(0.4) }
        }
        guard !all.isEmpty else { return }
        check(all.allSatisfy(\.moving), "\(name): everything moves")
        func turns(_ v: MovingView) -> Bool { v.layer?.sublayers?.contains { $0.animation(forKey: "turn") != nil } ?? false }
        if let r = all.first(where: { $0 is TurningRecord.Record }) {
            check(turns(r), "the record turns while the music plays")
            pause(false); wait(0.4); check(!turns(r), "a pause stops the record")
            let a = (r as? TurningRecord.Record)?.angle ?? 0
            pause(true); wait(0.4); check(turns(r), "and it goes on from \(String(format: "%.2f", a))"); check(a != 0, "not from the beginning")
        }
        motion.level = .calm; wait(0.5)
        let calm = moving(host).filter(\.moving)
        check(calm.allSatisfy { $0 is BulbLight.Light }, "\(name), calm: only bulbs twinkle (\(calm.count))")
        motion.level = .off; wait(0.5)
        check(moving(host).allSatisfy { !$0.moving }, "\(name), effects off: nothing moves")
        motion.level = .full; wait(0.8)
        check(moving(host).contains(where: \.moving), "\(name), full again: moves")
        nav.page = page == .home ? .library : .home; wait(0.5)
        check(all.allSatisfy { !$0.moving }, "\(name) put away: nothing moves")
        nav.page = page; wait(0.7)
        check(moving(host).contains(where: \.moving), "\(name) opened again: moves")
    }

    /// The view's layers as they are at this moment, on the film's dark blue.
    private static func picture(_ v: NSView, _ path: String) {
        let k: CGFloat = 1.5, w = Int(v.bounds.width * k), h = Int(v.bounds.height * k)
        guard w > 0, h > 0, let l = v.layer, let c = FilmRecord.context(w, h) else { return }
        c.setFillColor(NSColor(hex: RibsColor.film).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); c.scaleBy(x: k, y: k)
        (l.presentation() ?? l).render(in: c)
        guard let i = c.makeImage(), let png = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
