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
    let now = NowScreen()
    let updates = UpdateController()
    private let updateNotice = UpdateNotice()
    let access: SiteAccess
    /// How the last load of the site's page ended (nil: still loading, or never asked for).
    private var siteOpened: Bool?
    private var siteAsked: WKNavigation?
    /// The site has begun to answer since the last `load()`.
    private var siteBegan = false
    /// The page `load()` opens (the live check has its own).
    var sitePage = WebViewFactory.homeURL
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
    private var pageWatch: AnyCancellable?, nowWatch: AnyCancellable?

    /// `access`: the live check hands in its own (Access/AccessLive.swift).
    init(access: SiteAccess? = nil) {
        self.access = access ?? SiteAccess()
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
            return self.navigation.page == .web && self.window.isVisible && !self.mini.cardOpen && !self.now.isShown
        }
        navigation.onPlayLink = { [weak self] url in self?.nowPlaying.playLink(url) }
        navigation.attach(webView)
        navigation.playlists = playlist
        api.attach(to: webView)
        nowPlaying.trackActions.playlists = PlaylistBook(api: api, library: library, page: playlist, player: nowPlaying)
        window.contentView = NSHostingView(rootView: RootView(
            nav: navigation, theme: themes, webView: webView, api: api, library: library, catalog: catalog, home: home, playlist: playlist, player: nowPlaying, presence: nowPlaying.presence, mini: mini, now: now, under: now.under, updates: updates, access: self.access,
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
        nowPlaying.onUpcoming = { [weak self] t in self?.ambience.expect(t) }
        pulse.start(motion: motion, ambience: ambience)
        window.backgroundColor = NSColor(hex: SQDesign.tokens.sidebarBottom)
        webView.underPageBackgroundColor = NSColor(hex: SQDesign.tokens.contentBottom)
        // The site ignores the mouse while a native page covers it (no stray tooltips or cursors).
        pageWatch = navigation.$page.combineLatest(mini.$cardOpen, now.$phase).sink { [weak self] page, card, big in self?.webView.passive = page != .web || card || big != .closed }
        now.attach(player: nowPlaying, mini: mini, window: window, waveform: { [weak self] url in await self?.waveformURL(for: url) })
        // a page the user goes to (menu, a link) must be seen
        nowWatch = navigation.$page.dropFirst().removeDuplicates().sink { [weak self] _ in self?.now.close() }
        updates.isPlaying = { [weak self] in self?.nowPlaying.state.playing ?? false }
        updates.stopPlayback = { [weak self] in self?.nowPlaying.send(.pause) }
        updates.isSeen = { [weak self] in
            guard let w = self?.window else { return true }
            return !NSApp.isHidden && w.isVisible && !w.isMiniaturized && w.occlusionState.contains(.visible)
        }
        updates.tell = { [weak self] in self?.updateNotice.post($0) }
        updates.untell = { [weak self] in self?.updateNotice.withdraw() }
        updateNotice.needed = { [weak self] in self.map { !$0.updates.isSeen() } ?? false }
        updateNotice.opened = { [weak self] in
            guard let self else { return }
            show(); now.close(); if mini.cardOpen { mini.toggleCard() }
            updates.showCard()
        }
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
        now.themeChanged()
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

    func load() { (siteOpened, siteBegan) = (nil, false); siteAsked = webView.load(URLRequest(url: sitePage)) }

    /// Loads the page in the new way. While a connection of the old way hangs, WebKit makes a new page wait for it, until it is
    /// about 5 seconds old (measured, 24.12.2026); so the page is asked for again until the site begins to answer.
    private func loadAnew(_ gaps: [Double] = [2, 2, 2, 4, 8, 16]) {
        load()
        guard let gap = gaps.first else { return }
        let asked = siteAsked
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(gap * 1_000_000_000))
            guard let self, self.siteAsked === asked, !self.siteBegan, self.access.active else { return }
            self.loadAnew(Array(gaps.dropFirst()))
        }
    }

    /// Before `load()`: the way to SoundCloud is chosen before the first page asks for it.
    func startAccess() {
        access.onSwitch = { SiteAccess.switchApp($0) }
        access.notice = { [weak self] in self?.nowPlaying.say($0, for: $1) }
        // The page that is open stays; one that hangs in the old way or has failed is loaded again.
        access.onReachable = { [weak self] in
            guard let self, self.siteOpened != true, self.access.active || self.siteOpened == false else { return }
            self.loadAnew()
        }
        access.start()
    }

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
    func webView(_ w: WKWebView, didCommit navigation: WKNavigation!) { if w === webView { siteBegan = true } }
    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) { if w === webView { siteOpened = true } }
    func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { siteFailed(w, navigation, error) }
    func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { siteFailed(w, navigation, error) }
    private func siteFailed(_ w: WKWebView, _ navigation: WKNavigation?, _ error: Error) {
        // "cancelled" is another page taking its place; an old load may also end after the new one has begun
        if w === webView, siteOpened != true, navigation === siteAsked, (error as NSError).code != NSURLErrorCancelled { siteOpened = false }
    }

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
