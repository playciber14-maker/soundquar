import AppKit
import Combine
import SwiftUI

/// Where the small window goes.
enum MiniPlacement {
    static let margin: CGFloat = 24

    /// The saved place when it is still on some screen (a quarter of it at least), moved fully onto it; otherwise the bottom right corner of
    /// the first screen (the one it was left on may have been unplugged). `screens` are the visible frames, the main one first.
    static func origin(saved: CGPoint?, size: CGSize, screens: [CGRect]) -> CGPoint {
        guard let home = screens.first else { return saved ?? .zero }
        if let saved {
            let frame = CGRect(origin: saved, size: size)
            func shown(_ s: CGRect) -> CGFloat { let i = s.intersection(frame); return i.isNull ? 0 : i.width * i.height }
            if let best = screens.max(by: { shown($0) < shown($1) }), shown(best) >= size.width * size.height / 4 {
                return CGPoint(x: min(max(saved.x, best.minX), max(best.minX, best.maxX - size.width)),
                               y: min(max(saved.y, best.minY), max(best.minY, best.maxY - size.height)))
            }
        }
        return CGPoint(x: home.maxX - size.width - margin, y: home.minY + margin)
    }
}

/// The two faces of the mini player: a card inside the main window (the page behind it blurs) and a small window of its own
/// over other apps. Only one of them is open at a time.
@MainActor
final class MiniPlayer: NSObject, ObservableObject, NSWindowDelegate {
    static let size = NSSize(width: 340, height: 118)

    @Published private(set) var cardOpen = false
    @Published private(set) var windowOpen = false
    /// False when macOS refused the shortcut (shown in Settings).
    @Published private(set) var hotKeyWorks = true

    /// Handed in by the main window.
    var makeContent: () -> NSView = { NSView() }
    var showMain: () -> Void = {}
    var snapshot: (@escaping @MainActor (WindowSnapshot?) -> Void) -> Void = { $0(nil) }
    /// The blurred window behind the open card.
    private(set) var backdrop: WindowSnapshot?
    private var opening = 0                      // a later command wins over a picture still being made

    private var panel: NSPanel?
    private var screenWatch: NSObjectProtocol?
    private lazy var hotKey = HotKey { [weak self] in self?.toggleWindow() }

    // MARK: Card

    func openCard() {
        closeWindow()
        showMain()
        guard !cardOpen else { return }
        opening += 1
        let my = opening
        snapshot { [weak self] picture in
            guard let self, my == self.opening else { return }
            self.backdrop = picture
            self.cardOpen = true
        }
    }
    func closeCard() {
        opening += 1
        if cardOpen { cardOpen = false; backdrop = nil }
    }
    func toggleCard() { cardOpen ? closeCard() : openCard() }

    // MARK: Window

    func toggleWindow() { windowOpen ? closeWindow() : openWindow() }

    func openWindow() {
        closeCard()
        let p = panel ?? makePanel()
        panel = p
        applyLevel()
        place(p)
        p.orderFrontRegardless()                 // the app in front keeps the keyboard
        windowOpen = true
    }

    func closeWindow() {
        guard windowOpen else { return }
        panel?.orderOut(nil)
        panel = nil                              // closed, it costs nothing
        windowOpen = false
    }

    /// Back from the small window to the big one.
    func backToMain() { closeWindow(); showMain() }

    func applyLevel() { panel?.level = Prefs.miniOnTop ? .floating : .normal }

    func applyHotKey() {
        guard Prefs.miniHotKey else { hotKey.unregister(); hotKeyWorks = true; return }
        hotKeyWorks = hotKey.register()
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.title = "SoundQuar"
        p.contentView = makeContent()
        p.setContentSize(Self.size)
        p.delegate = self
        if screenWatch == nil {
            screenWatch = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { if let self, let p = self.panel { self.place(p) } }
                }
        }
        return p
    }

    private func place(_ p: NSPanel) {
        let screens = ([NSScreen.main].compactMap { $0 } + NSScreen.screens).map(\.visibleFrame)
        placing = true
        p.setFrameOrigin(MiniPlacement.origin(saved: Prefs.miniOrigin, size: Self.size, screens: screens))
        placing = false
    }
    private var placing = false                  // moved by the app, not by the user

    func windowDidMove(_ notification: Notification) {
        guard !placing, let p = panel, p.isVisible else { return }
        Prefs.miniOrigin = p.frame.origin
    }
}

/// Takes the first click even when another app is in front, so Play works at once.
final class MiniHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
