import AppKit
import WebKit

/// Some tracks SoundCloud hands out only encrypted. AVPlayer cannot play those, and SoundQuar does not touch the encryption:
/// SoundCloud's own embedded player (the widget any website may put on its page) plays them, in a web view nobody sees.
/// It gets its key by itself; the app only gives it the orders of the official Widget API: play, pause, jump, volume.
/// `StreamResolver` gives such a track the address "soundquar-widget:<id>", and `NativePlayer` opens it here.
enum WidgetAddress {
    private static let scheme = "soundquar-widget"
    static func url(_ id: Int) -> URL { URL(string: "\(scheme):\(id)")! }
    static func track(_ url: URL) -> Int? { url.scheme == scheme ? Int(url.absoluteString.dropFirst(scheme.count + 1)) : nil }
}

/// What the embedded player tells about one track. Seconds.
enum WidgetEvent: Equatable {
    case ready(Double)          // it can be started; how long it is
    case playing(Double), paused(Double)
    case at(Double)             // a few times a second while it plays
    case ended(Double)
    case refused                // SoundCloud does not let it be played here
    case lost                   // the player itself is gone or did not open
}

/// One track in the embedded player.
@MainActor
protocol WidgetTrack: AnyObject {
    var onEvent: ((WidgetEvent) -> Void)? { get set }
    func play()
    func pause()
    func seek(to seconds: Double)
    func setVolume(_ v: Double)         // 0...1
    func ask()                          // tell where it is now
    func close()
}

/// The page with the embedded players: one for the track that plays, one more while the next one is being got ready. It is made
/// when the first such track comes and let go some time after the last one.
@MainActor
final class WidgetPage: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = WidgetPage()

    /// One of the players began to sound (WebKit then takes the media keys for itself, see `NowPlayingBridge.keepKeys`).
    var onSound: (() -> Void)?
    private(set) var web: WKWebView?
    private var window: NSWindow?
    private var open = false                    // the page is there and knows the Widget API
    private var waiting: [String] = []          // orders given before that
    private var tracks: [Int: One] = [:]
    private var last = 0
    private var idle: Task<Void, Never>?
    private var awake: NSObjectProtocol?
    private let api: String, player: String, patience: Double

    /// The go-between's port while the help with access is on (Access/), as for the site's window.
    private static var port: UInt16?
    static func use(port: UInt16?) {
        self.port = port
        shared.throughDoor()
    }

    /// The self-test hands in its own small Widget API.
    init(api: String = #"<script src="https://w.soundcloud.com/player/api.js"></script>"#,
         player: String = "https://w.soundcloud.com/player/", patience: Double = 120) {
        self.api = api; self.player = player; self.patience = patience
    }

    func open(_ id: Int) -> WidgetTrack {
        idle?.cancel()
        last += 1
        let one = One(self, last)
        tracks[last] = one
        if web == nil { make() }
        order("put(\(last), \(id))")
        return one
    }

    var count: Int { tracks.count }

    // MARK: The page

    private func make() {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()                       // no account, nothing kept
        c.mediaTypesRequiringUserActionForPlayback = []
        c.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        c.preferences.inactiveSchedulingPolicy = .none              // it works although nobody sees it
        c.userContentController.add(Ear(self), name: "widget")
        let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 420, height: 300), configuration: c)
        w.navigationDelegate = self
        // Without a window WebKit plays nothing; a window that is never shown is enough.
        let win = NSWindow(contentRect: w.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        win.isReleasedWhenClosed = false
        win.isExcludedFromWindowsMenu = true
        win.contentView = w
        web = w; window = win; open = false
        throughDoor()
        w.loadHTMLString(page, baseURL: URL(string: "https://localhost/"))
    }

    private func throughDoor() { web?.configuration.websiteDataStore.proxyConfigurations = Self.port.map { [Fetch.proxy($0)] } ?? [] }

    private var page: String {
        """
        <!doctype html><meta charset="utf-8"><meta name="referrer" content="no-referrer"><body>\(api)<script>
        const all = {}, tell = (k, e, ms) => webkit.messageHandlers.widget.postMessage({ k, e, s: (ms || 0) / 1000 });
        function put(k, id) {
          const f = document.createElement('iframe');
          f.allow = 'autoplay; encrypted-media'; f.width = 400; f.height = 120;
          f.src = '\(player)?url=' + encodeURIComponent('https://api.soundcloud.com/tracks/' + id) + '&auto_play=false&hide_related=true&show_comments=false';
          document.body.appendChild(f);
          const w = SC.Widget(f), E = SC.Widget.Events, one = all[k] = { f, w, told: -1000 }, at = d => d && d.currentPosition;
          w.bind(E.ERROR, () => tell(k, 'error'));
          w.bind(E.READY, () => w.getDuration(ms => tell(k, 'ready', ms)));
          w.bind(E.PLAY, d => tell(k, 'play', at(d)));
          w.bind(E.PAUSE, d => tell(k, 'pause', at(d)));
          w.bind(E.FINISH, d => tell(k, 'end', at(d)));
          w.bind(E.PLAY_PROGRESS, d => { const now = performance.now(); if (now - one.told > 300) { one.told = now; tell(k, 'at', at(d)); } });
        }
        function ask(k) { const one = all[k]; if (one) one.w.getPosition(ms => { if (all[k]) tell(k, 'at', ms); }); }
        function drop(k) { const one = all[k]; delete all[k]; if (one) one.f.remove(); }
        tell(0, typeof SC === 'object' || typeof SC === 'function' ? 'open' : 'none');
        </script></body>
        """
    }

    fileprivate func order(_ js: String) {
        guard open else { waiting.append(js); return }
        web?.evaluateJavaScript(js + "; 0")
    }

    fileprivate func close(_ k: Int) {
        guard tracks.removeValue(forKey: k) != nil else { return }
        order("drop(\(k))")
        stayAwake()
        guard tracks.isEmpty else { return }
        if !open { letGo(); return }                                // it never opened: the next try starts afresh
        idle?.cancel()
        idle = Task { [weak self, patience] in
            try? await Task.sleep(nanoseconds: UInt64(patience * 1_000_000_000))
            guard let self, !Task.isCancelled, self.tracks.isEmpty else { return }
            self.letGo()
        }
    }

    private func letGo() {
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "widget")
        web?.navigationDelegate = nil
        web?.stopLoading()
        window?.contentView = nil
        web = nil; window = nil; open = false; waiting = []
    }

    private func broken() {
        let all = tracks.values
        letGo()
        all.forEach { $0.hear(.lost) }
    }

    /// While it sounds, macOS must not put the app to sleep: the app itself is silent then.
    private func stayAwake() {
        let sounds = tracks.values.contains(where: \.sounds)
        if sounds, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "SoundCloud's player plays a track")
        } else if !sounds, let a = awake {
            ProcessInfo.processInfo.endActivity(a)
            awake = nil
        }
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.webView === web, m.frameInfo.isMainFrame, let d = m.body as? [String: Any],
              let k = d["k"] as? Int, let e = d["e"] as? String else { return }
        let s = (d["s"] as? NSNumber)?.doubleValue ?? 0
        switch e {
        case "open":
            open = true
            let all = waiting
            waiting = []
            all.forEach(order)
        case "none": broken()
        default:
            guard let one = tracks[k] else { return }               // closed meanwhile
            switch e {
            case "error": one.hear(.refused)
            case "ready": one.hear(.ready(s))
            case "play": one.sounds = true; one.hear(.playing(s)); onSound?()
            case "pause": one.sounds = false; one.hear(.paused(s))
            case "end": one.sounds = false; one.hear(.ended(s))
            case "at": one.hear(.at(s))
            default: break
            }
            stayAwake()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { if webView === web { broken() } }

    /// WebKit holds its message handlers strongly.
    private final class Ear: NSObject, WKScriptMessageHandler {
        weak var page: WidgetPage?
        init(_ p: WidgetPage) { page = p }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { page?.userContentController(c, didReceive: m) }
    }

    private final class One: WidgetTrack {
        var onEvent: ((WidgetEvent) -> Void)?
        var sounds = false
        private weak var page: WidgetPage?
        private let k: Int
        private var volume = 0.0
        private var over = false
        init(_ p: WidgetPage, _ k: Int) { page = p; self.k = k }

        func hear(_ e: WidgetEvent) {
            if over { return }
            if case .ready = e { setVolume(volume) }                 // before the first sound: the widget itself starts at full volume
            onEvent?(e)
        }
        private func order(_ js: String) { if !over { page?.order("all[\(k)] && all[\(k)].w.\(js)") } }
        func play() { order("play()") }
        func pause() { order("pause()") }
        func seek(to s: Double) { order("seekTo(\(Int(max(0, s) * 1000)))") }
        func setVolume(_ v: Double) { volume = min(max(0, v), 1); order("setVolume(\(String(format: "%.2f", volume * 100)))") }
        func ask() { if !over { page?.order("ask(\(k))") } }
        func close() { if !over { over = true; sounds = false; onEvent = nil; page?.close(k) } }
    }
}
