import AppKit
import SwiftUI
import WebKit

/// Mirrors the state of the WKWebView for the native sidebar and top bar.
@MainActor
final class NavigationModel: ObservableObject {
    enum Section: CaseIterable {
        case home, search, discover, library, history
    }

    enum Page { case web, settings, library, catalog, home, history, playlist }

    /// What the content area shows: the site, or the in-app settings page.
    @Published var page: Page = .home
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var url: URL?
    @Published var searchText = ""
    @Published var focusSearchTick = 0
    @Published var collapsed: Bool {
        didSet { UserDefaults.standard.set(collapsed, forKey: "sidebarCollapsed") }
    }

    private weak var webView: WKWebView?
    private var observers: [NSKeyValueObservation] = []

    init() {
        collapsed = UserDefaults.standard.bool(forKey: "sidebarCollapsed")
    }

    func attach(_ webView: WKWebView) {
        self.webView = webView
        observers = [
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] w, _ in
                Task { @MainActor in self?.canGoBack = w.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] w, _ in
                Task { @MainActor in self?.canGoForward = w.canGoForward }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] w, _ in
                Task { @MainActor in self?.isLoading = w.isLoading }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] w, _ in
                Task { @MainActor in self?.url = w.url }
            },
        ]
    }

    // MARK: Actions

    func back() {
        if page == .playlist { closePlaylist(); return }
        page = .web; webView?.goBack()
    }

    // MARK: Playlist page

    /// The model behind the playlist page (set by the window; previews set their own).
    var playlists: PlaylistModel?
    /// The page the playlist was opened from, to return to it (its scroll position is kept: pages stay built).
    @Published private(set) var playlistReturn: Page = .library

    func openPlaylist(_ ref: PlaylistRef) {
        if page != .playlist { playlistReturn = page }
        playlists?.open(ref)
        page = .playlist
    }

    func closePlaylist() { page = playlistReturn == .playlist ? .library : playlistReturn }
    func forward() { page = .web; webView?.goForward() }
    func reload() { page = .web; webView?.reload() }
    func openSettings() { page = .settings }
    func openLibrary() { page = .library }
    func openCatalog() { page = .catalog }
    func openHome() { page = .home }
    /// Bumped to put the cursor into the Catalog's search field.
    @Published var catalogSearchTick = 0
    func openCatalogSearch() { page = .catalog; catalogSearchTick += 1 }

    /// Opens a soundcloud.com page (for example a track) in the site view.
    func openURL(_ url: URL?) {
        guard let url, let host = url.host, host.hasSuffix("soundcloud.com") else { return }
        page = .web
        // Already there (for example after a failed automatic start): just show it. Loading it again
        // would restart the whole site and stop whatever is playing.
        if let cur = webView?.url, Self.samePage(cur, url) { return }
        webView?.load(URLRequest(url: url))
    }

    nonisolated static func samePage(_ a: URL, _ b: URL) -> Bool {
        func norm(_ u: URL) -> String {
            var p = (u.path.removingPercentEncoding ?? u.path).lowercased()
            while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
            return (u.host ?? "").lowercased().replacingOccurrences(of: "www.", with: "") + p
        }
        return norm(a) == norm(b)
    }
    func closeSettings() { page = .web }
    func focusSearch() { focusSearchTick += 1 }

    func open(path: String) {
        guard let u = URL(string: "https://soundcloud.com" + path) else { return }
        page = .web
        webView?.load(URLRequest(url: u))
    }

    func open(_ section: Section) {
        switch section {
        case .home: openHome()
        case .search: focusSearch()
        case .discover: openCatalog()
        case .library: openLibrary()
        case .history: page = .history
        }
    }

    /// A query from the top bar, handed to the Catalog's own search (with its filters).
    @Published private(set) var catalogQuery: (text: String, tick: Int) = ("", 0)
    private var handledQueryTick = 0

    /// The top-bar query, once: nil if it was already handed out (so the Catalog does not search it again
    /// when opened later from the sidebar).
    func takeCatalogQuery() -> String? {
        guard catalogQuery.tick > handledQueryTick else { return nil }
        handledQueryTick = catalogQuery.tick
        return catalogQuery.text
    }

    /// A soundcloud.com address pasted into the top bar's search: it is played, not searched for.
    var onPlayLink: ((URL) -> Void)?

    /// The top bar's search opens SoundQuar's search in the Catalog (not the site's search page).
    func submitSearch() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let link = LinkTarget.link(in: q), let onPlayLink { onPlayLink(link); return }
        page = .catalog
        catalogQuery = (q, catalogQuery.tick + 1)
    }

    // MARK: State

    private static func section(of p: Page) -> Section? {
        switch p {
        case .library: return .library
        case .catalog: return .discover
        case .home: return .home
        case .history: return .history
        case .web, .settings, .playlist: return nil
        }
    }

    var activeSection: Section? {
        if page == .playlist { return Self.section(of: playlistReturn) }
        if page == .library { return .library }
        if page == .catalog { return .discover }
        if page == .home { return .home }
        if page == .history { return .history }
        guard page == .web else { return nil }
        guard let url, let host = url.host, host.hasSuffix("soundcloud.com") else { return nil }
        let p = url.path
        if p == "/" || p.isEmpty { return .home }
        if p.hasPrefix("/search") { return .search }
        if p.hasPrefix("/discover") { return .discover }
        if p.hasPrefix("/you/history") { return .history }
        if p.hasPrefix("/you") { return .library }
        return nil
    }
}
