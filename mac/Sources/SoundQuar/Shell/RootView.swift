import SwiftUI
import WebKit

struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct RootView: View {
    @ObservedObject var nav: NavigationModel
    @ObservedObject var theme: ThemeManager
    let webView: WKWebView
    let api: SCApi
    // Pages observe their own models; the frame only passes them on, so it does not redraw when they change.
    let library: LibraryModel
    let catalog: CatalogModel
    let home: HomeModel
    let playlist: PlaylistModel
    let player: NowPlayingBridge
    @ObservedObject var presence: PlayerPresence
    let mini: MiniPlayer
    /// The big "Сейчас играет" screen; while it covers the window the pages under it are hidden.
    let now: NowScreen
    @ObservedObject var under: NowUnder
    let updates: UpdateController
    let access: SiteAccess
    let motion: MotionGate
    @ObservedObject var ambience: Ambience
    let pulse: PulseClock
    var onDiscordChange: () -> Void
    var onDebugChange: () -> Void
    /// Native pages built so far (they stay, hidden, after another page is opened).
    @State private var built: Set<NavigationModel.Page> = []

    @ViewBuilder
    private func pageLayer<Page: View>(_ page: NavigationModel.Page, @ViewBuilder _ content: () -> Page) -> some View {
        let shown = nav.page == page
        if shown || built.contains(page) {
            // Each page lives in its own hosting view. A hidden one is not updated: when the data loads in
            // the background it would otherwise redraw every kept page at once (scrolling the shown one
            // dropped to 16 frames/s on real data, 2026-11-27). It catches up when shown again.
            PageHost(page: page, visible: shown && !under.covered, content: content()
                .environmentObject(motion)
                .environmentObject(ambience)
                .environmentObject(pulse)
                .environment(\.pulseClock, pulse)
                .environment(\.playingArtwork, ambience.playingArtwork)
                .environment(\.playingPage, ambience.playingPage)
                .environment(\.trackQueue, player.trackActions)
                .preferredColorScheme(SQDesign.tokens.light ? .light : .dark))
                // No zIndex, allowsHitTesting or accessibilityHidden by visibility here: changing them made SwiftUI
                // take every page's AppKit view out and put it back on each switch, and the key-view loop of the
                // whole window was rebuilt (~30 ms, stage 20). PageHost itself makes a hidden page transparent,
                // deaf to clicks and invisible to accessibility.
        }
    }

    /// After start-up, the pages not opened yet are built in the background one by one, so even the first
    /// visit is instant (each build blocks the main thread once, while nothing is being scrolled yet).
    private func prewarm() async {
        guard !AppMode.preview else { return }
        try? await Task.sleep(for: .seconds(4))
        for p in [NavigationModel.Page.library, .catalog, .history, .home, .settings] where !built.contains(p) {
            built.insert(p)
            try? await Task.sleep(for: .milliseconds(700))
        }
    }

    var body: some View {
        // The sidebar is a narrow rail; when hovered it slides out over the page, so the page keeps its place.
        ZStack(alignment: .leading) {
        HStack(spacing: 0) {
            Color.clear.frame(width: SidebarView.railWidth)
            VStack(spacing: 0) {
                TopBarView(nav: nav, theme: theme, updates: updates)
                    .allowsHitTesting(!under.covered).accessibilityHidden(under.covered)        // no tooltips through the big screen
                ZStack {
                    // The site stays loaded (music keeps playing) while a native page is shown.
                    // It is covered by the native page's opaque background instead of being made
                    // transparent: with opacity 0 (even 0.01) WebKit marks the page `hidden`, and the site
                    // then does not draw a newly opened track page, so its Play button never appears.
                    WebViewHost(webView: webView)
                        .allowsHitTesting(nav.page == .web)
                        .accessibilityHidden(nav.page != .web || under.covered)
                    // One opaque living background under all native pages (the site must not show through
                    // while pages cross-fade), shown and removed without animation.
                    // (It is the pages' background, not a sibling: as a sibling its 10-a-second pulse updates
                    // re-ran the layout of the pages next to it.)
                    ZStack {
                    // Pages stay built once opened (hidden when another is shown): opening one again is
                    // instant and the cross-fade plays fully. Building a page took 100-660 ms (2026-11-27).
                    pageLayer(.library) {
                        LibraryPage(model: library, nav: nav, theme: theme, player: player,
                                    bottomInset: presence.hasTrack ? PlayerBar.height + 22 : 0)
                    }
                    pageLayer(.home) {
                        HomePage(model: home, library: library, catalog: catalog, nav: nav, theme: theme, player: player,
                                 bottomInset: presence.hasTrack ? PlayerBar.height + 22 : 0)
                    }
                    pageLayer(.history) {
                        HistoryPage(library: library, nav: nav, theme: theme, player: player,
                                    bottomInset: presence.hasTrack ? PlayerBar.height + 22 : 0)
                    }
                    pageLayer(.catalog) {
                        CatalogPage(model: catalog, library: library, nav: nav, theme: theme, player: player,
                                    bottomInset: presence.hasTrack ? PlayerBar.height + 22 : 0)
                    }
                    pageLayer(.playlist) {
                        PlaylistPage(model: playlist, nav: nav, theme: theme, player: player,
                                     bottomInset: presence.hasTrack ? PlayerBar.height + 22 : 0)
                    }
                    pageLayer(.settings) {
                        SettingsPage(theme: theme, nav: nav, mini: mini, updates: updates, access: access, api: api, eq: player.equalizer, openEqualizer: { player.openEqualizer() }, bottomInset: presence.hasTrack ? PlayerBar.height + 22 : 0,
                                     onDiscordChange: onDiscordChange, onDebugChange: onDebugChange)
                    }
                    }
                    .background {
                        if nav.page != .web { PageBackground().transition(.identity) }
                    }
                }
                .animation(.easeInOut(duration: 0.18), value: nav.page)
                .overlay(alignment: .bottom) {
                    if presence.hasTrack {
                        PlayerBarSlot(mini: mini, under: under, now: now, player: player, nav: nav, accent: theme.effectiveAccent)
                            .frame(maxWidth: SQDesign.look == .ribs ? .infinity : 1040)
                            .padding(.horizontal, SQDesign.look == .ribs ? 0 : 22).padding(.bottom, SQDesign.look == .ribs ? 0 : 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: presence.hasTrack)
                // the queue screen: on the right, over the page, above the player bar
                .overlay(alignment: .bottomTrailing) {
                    if presence.queueOpen && presence.hasTrack {
                        QueuePanel(queue: player.queue, player: player, accent: theme.effectiveAccent)
                            .padding(.top, SQDesign.look == .ribs ? 0 : 12).padding(.trailing, SQDesign.look == .ribs ? 30 : 22)
                            .padding(.bottom, SQDesign.look == .ribs ? PlayerBar.height + 14 : PlayerBar.height + 16 + 10)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.88), value: presence.queueOpen)
                // the equalizer, in the same place
                .overlay(alignment: .bottomTrailing) {
                    if presence.equalizerOpen && !under.covered {
                        EqualizerPanel(eq: player.equalizer, accent: theme.effectiveAccent) { player.closeEqualizer() }
                            .padding(.top, SQDesign.look == .ribs ? 0 : 12).padding(.trailing, SQDesign.look == .ribs ? 30 : 22)
                            .padding(.bottom, !presence.hasTrack ? 24 : SQDesign.look == .ribs ? PlayerBar.height + 14 : PlayerBar.height + 16 + 10)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.88), value: presence.equalizerOpen)
                // a new version: by the menu, above the player bar (the queue and the equalizer are on the other side)
                .overlay(alignment: .bottomLeading) {
                    UpdateSlot(updates: updates, hidden: under.covered, accent: theme.effectiveAccent)
                        .padding(.leading, 22)
                        .padding(.bottom, !presence.hasTrack ? 24 : SQDesign.look == .ribs ? PlayerBar.height + 14 : PlayerBar.height + 16 + 10)
                }
                .overlay(alignment: .bottom) {
                    if let notice = presence.notice {
                        Text(notice)
                            .font(.sq(13, .medium)).foregroundStyle(Palette.textPrimary).lineLimit(3).multilineTextAlignment(.center)
                            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 36)
                            .background(RoundedRectangle(cornerRadius: 18).fill(Palette.surface.opacity(0.95)))
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.ink.opacity(0.12), lineWidth: 1))
                            .frame(maxWidth: 620)
                            .shadow(color: Palette.shade(0.4), radius: 12, y: 4)
                            .padding(.bottom, presence.hasTrack ? PlayerBar.height + 22 : 24)
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: presence.notice)
            }
            .background(LinearGradient(colors: [Palette.contentTop, Palette.contentBottom],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
        }
            if !under.covered {                     // else it would slide out under the big screen when the mouse is at the edge
                SidebarView(nav: nav, theme: theme)
                    .zIndex(1).transition(.identity)
            }
            NowOverlay(now: now, player: player, accent: theme.effectiveAccent)
                .zIndex(1.5)
            EqualizerOverNow(under: under, presence: presence, player: player, accent: theme.effectiveAccent)
                .zIndex(1.7)
            MiniPlayerOverlay(mini: mini, player: player, accent: theme.effectiveAccent)
                .zIndex(2)
            if let book = player.trackActions.playlists { NewPlaylistOverlay(book: book, accent: theme.effectiveAccent).zIndex(3) }
        }
        .ignoresSafeArea()
        .preferredColorScheme(SQDesign.tokens.light ? .light : .dark)
        .environmentObject(motion)
        .environmentObject(ambience)
        .environmentObject(pulse)
        .environment(\.pulseClock, pulse)
        .environment(\.playingArtwork, ambience.playingArtwork)
        .onAppear { built.insert(nav.page) }
        .onChange(of: nav.page) { _, p in built.insert(p) }
        .task { await prewarm() }
        // A new preset re-creates every page so nothing keeps the old colours or fonts.
        .id(theme.preset)
    }
}
