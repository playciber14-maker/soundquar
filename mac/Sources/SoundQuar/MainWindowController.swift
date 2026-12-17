import AppKit
import Combine
import WebKit
import SwiftUI

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    let window: NSWindow
    let webView: SiteWebView
    let nowPlaying = NowPlayingBridge()
    let themes = ThemeManager()
    let navigation = NavigationModel()
    let mini = MiniPlayer()
    let updates = UpdateController()
    private let apiLog = ApiDebugLog()
    let api = SCApi()
    lazy var library = LibraryModel(api: api)
    lazy var catalog = CatalogModel(api: api)
    lazy var home = HomeModel(api: api, catalog: catalog)
    lazy var playlist = PlaylistModel(api: api)
    let motion = MotionGate()
    let ambience = Ambience()
    let pulse = PulseClock()
    private var popups: [NSWindow] = []
    private var pageWatch: AnyCancellable?

    override init() {
        let config = WebViewFactory.makeConfiguration()
        config.userContentController.add(nowPlaying, name: "cumulus")
        config.userContentController.add(apiLog, name: "cumulusdebug")
        webView = SiteWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = true
        webView.underPageBackgroundColor = NSColor(srgbRed: 0.10, green: 0.05, blue: 0.15, alpha: 1)

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "SoundQuar"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(srgbRed: 0.07, green: 0.05, blue: 0.10, alpha: 1)
        window.minSize = NSSize(width: 860, height: 560)
        window.isReleasedWhenClosed = false
        if !window.setFrameUsingName("MainWindow") { window.center() }
        window.setFrameAutosaveName("MainWindow")

        super.init()
        window.delegate = self
        nowPlaying.attach(to: webView)
        nowPlaying.configureNative(api: api)
        nowPlaying.onLikeChanged = { [weak self] t, on in self?.library.noteLike(t, on: on) }
        nowPlaying.siteVisible = { [weak self] in
            guard let self else { return false }
            return self.navigation.page == .web && self.window.isVisible && !self.mini.cardOpen
        }
        navigation.onPlayLink = { [weak self] url in self?.nowPlaying.playLink(url) }
        navigation.attach(webView)
        navigation.playlists = playlist
        api.attach(to: webView)
        window.contentView = NSHostingView(rootView: RootView(
            nav: navigation, theme: themes, webView: webView, api: api, library: library, catalog: catalog, home: home, playlist: playlist, player: nowPlaying, presence: nowPlaying.presence, mini: mini, updates: updates,
            motion: motion, ambience: ambience, pulse: pulse,
            onDiscordChange: { (NSApp.delegate as? AppDelegate)?.applyDiscordSettings() },
            onDebugChange: { [weak self] in
                self?.installScripts()
                self?.webView.reload()
            }))
        installScripts()
        themes.onChange = { [weak self] in self?.themeChanged() }
        motion.watch(window)
        ambience.waveformFor = { [weak self] url in await self?.waveformURL(for: url) }
        ambience.follow(nowPlaying)
        pulse.start(motion: motion, ambience: ambience)
        window.backgroundColor = NSColor(hex: SQDesign.tokens.sidebarBottom)
        webView.underPageBackgroundColor = NSColor(hex: SQDesign.tokens.contentBottom)
        // The site ignores the mouse while a native page covers it (no stray tooltips or cursors).
        pageWatch = navigation.$page.combineLatest(mini.$cardOpen).sink { [weak self] page, card in self?.webView.passive = page != .web || card }
        updates.isPlaying = { [weak self] in self?.nowPlaying.state.playing ?? false }
        updates.stopPlayback = { [weak self] in self?.nowPlaying.send(.pause) }
        mini.showMain = { [weak self] in self?.show() }
        mini.snapshot = { [weak self] done in
            guard let self, let view = self.window.contentView else { done(nil); return }
            WindowSnapshot.take(view, site: self.navigation.page == .web ? self.webView : nil, done: done)
        }
        mini.makeContent = { [weak self] in
            guard let self else { return NSView() }
            return MiniHostingView(rootView: MiniPlayerWindowView(player: self.nowPlaying, theme: self.themes, ambience: self.ambience, mini: self.mini))
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    /// (Re)installs the page scripts: current stylesheet + player bridge.
    func installScripts() {
        let ucc = webView.configuration.userContentController
        ucc.removeAllUserScripts()
        if let apiScript = SCApi.makeScript() { ucc.addUserScript(apiScript) }
        if let vol = NowPlayingBridge.makeVolumeScript() { ucc.addUserScript(vol) }
        if let dbg = ApiDebugLog.userScript() { ucc.addUserScript(dbg) }
        ucc.addUserScript(themes.userScript())
        if let bridge = NowPlayingBridge.makeScript() { ucc.addUserScript(bridge) }
    }

    private func themeChanged() {
        window.backgroundColor = NSColor(hex: SQDesign.tokens.sidebarBottom)
        webView.underPageBackgroundColor = NSColor(hex: SQDesign.tokens.contentBottom)
        installScripts()                       // future page loads
        evaluate(themes.liveUpdateJS())        // the page that is open right now
    }

    /// The waveform of a track page: from tracks the pages already loaded, else asked from the site.
    private func waveformURL(for page: URL) async -> URL? {
        let known = home.mixTracks + home.secondMixTracks + home.deeper + Array(home.favoriteFresh.values)
            + library.recent + library.liked + library.fresh + library.history.map(\.track)
        if let t = known.first(where: { $0.permalinkURL.map { NavigationModel.samePage($0, page) } ?? false }) {
            return t.waveformURL
        }
        return (try? await library.resolve(page))?.waveformURL
    }

    func load() { webView.load(URLRequest(url: WebViewFactory.homeURL)) }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func evaluate(_ js: String) {
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // Closing the window only hides it, so music keeps playing.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === window {
            sender.orderOut(nil)
            return false
        }
        return true
    }
}

extension MainWindowController: WKNavigationDelegate {
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        // Links the user clicks that lead outside SoundCloud open in the default browser.
        if navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame ?? true,
           let url = navigationAction.request.url,
           !WebViewFactory.isInternal(url),
           ["http", "https"].contains(url.scheme ?? "") {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
}

extension MainWindowController: WKUIDelegate {
    // Sign-in popups (Google/Apple/Facebook) open in a small second window
    // that shares the same session.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        let url = navigationAction.request.url
        if let url, url.absoluteString != "about:blank", !WebViewFactory.isInternal(url) {
            if ["http", "https"].contains(url.scheme ?? "") { NSWorkspace.shared.open(url) }
            return nil
        }
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        popup.isInspectable = true
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = popup
        w.center()
        w.delegate = self
        popups.append(w)
        w.makeKeyAndOrderFront(nil)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let w = popups.first(where: { $0.contentView === webView }) {
            popups.removeAll { $0 === w }
            w.orderOut(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let w = notification.object as? NSWindow { popups.removeAll { $0 === w } }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable () -> Void) {
        let a = NSAlert(); a.messageText = message; a.runModal(); completionHandler()
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }
}
