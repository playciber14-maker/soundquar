import AppKit
import Foundation
import WebKit

/// Checks of "Access to SoundCloud" that need the internet: the real SoundCloud behind a pretend provider that closes it the way
/// the first report from a closed network described (`AccessWorld.real`). Nobody signs in, no window opens, the volume is zero.
/// It writes host names, times and results; never addresses of streams.
@MainActor
enum AccessLive {
    nonisolated private static let closed = [AccessProbe.site, AccessProbe.covers]
    private static var bad = 0
    private static func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { bad += 1 } }

    static func run(_ part: String) -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        AppMode.preview = true                              // the pages load nothing and the saved copies of the person are left alone
        NSApplication.shared.setActivationPolicy(.prohibited)
        var over = false
        Task { @MainActor in
            switch part {
            case "look": await looks()
            case "site": await site()
            case "sound": await sound()
            case "app": await app()
            case "next": await nextStart()
            case "open": await openNetwork()
            case "hang": await hanging(after: 0.5)
            case "hang2": await hanging(after: 5.5)
            default: check(false, "unknown part \(part)")
            }
            over = true
        }
        while !over { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        print(bad == 0 ? "ACCESS \(part) OK" : "ACCESS \(part): \(bad) FAILED")
        return bad == 0 ? 0 : 1
    }

    private static func waiting<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in inBackground("access-live") { c.resume(returning: work()) } }
    }

    // MARK: What a look says

    private static func looks() async {
        let dns = Set(ProtectedDNS.servers.map(\.ip))
        let both = Found.closed(way: .both, covers: true), nothing = Found.closed(way: nil, covers: false)
        let cases: [(String, Doors, Found)] = [
            ("an open network", .real(), .open),
            ("the provider of the first report", AccessWorld.real(.either, closed), both),
            ("only the covers are closed", AccessWorld.real(.packet, [AccessProbe.covers]), both),
            ("a provider that reads everything", AccessWorld.real(.all, closed), nothing),
            ("a lying DNS and the protected one shut", AccessWorld.real(.nothing, closed, shut: { dns.contains($0) }), nothing),
            ("no cable", AccessWorld.real(.nothing, [], shut: { _ in true }), .offline),
        ]
        await withTaskGroup(of: Void.self) { g in
            for (name, doors, wanted) in cases {
                g.addTask { @MainActor in
                    let notes = AccessProbe.Notes(), t = Date()
                    final class Early: @unchecked Sendable { var after = 0.0 }
                    let early = Early()
                    let found = await waiting { AccessProbe.look(doors, notes) { _ in early.after = Date().timeIntervalSince(t) } }
                    check(found == wanted, "\(name): \(found) in \(time(t)), help known after \(String(format: "%.1f", early.after)) s")
                    if found != wanted { print("     " + notes.lines.joined(separator: "\n     ")) }
                }
            }
        }
        // each way by itself against the real servers ("late" needs the real network to repeat a lost packet)
        for way in Way.tried {
            let r = await waiting { () -> [String] in
                closed.map { host in
                    guard let g = GoBetween(.real(), way: way) else { return "no door" }
                    let s = Fetch.session(through: g.port, timeout: 8), t = Date()
                    defer { s.invalidateAndCancel() }
                    switch Fetch.wait(s, URLRequest(url: URL(string: "https://\(host)/")!), max: 50_000) {
                    case .success(let a): return "\(host) \(a.code) in \(time(t))"
                    case .failure(let f): return "FAILED \(host) \(f)"
                    }
                }
            }
            check(!r.contains { $0.contains("FAILED") }, "\(way): \(r.joined(separator: ", "))")
        }
    }

    // MARK: The site's window

    nonisolated private static func time(_ since: Date) -> String { String(format: "%.2f s", Date().timeIntervalSince(since)) }

    private static func window(_ port: UInt16) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.websiteDataStore.proxyConfigurations = [Fetch.proxy(port)]
        c.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        if let s = SCApi.makeScript() { c.userContentController.addUserScript(s) }
        return WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: c)
    }
    /// Loads a page of the site; the seconds it took, nil: it did not open.
    private static func open(_ w: WKWebView, _ path: String, limit: Double) async -> Double? {
        let t = Date()
        w.load(URLRequest(url: URL(string: "https://soundcloud.com\(path)")!, cachePolicy: .reloadIgnoringLocalCacheData))
        // right after `load` the window may still say it is not loading
        while Date().timeIntervalSince(t) < limit {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if !w.isLoading, await ready(w) { return Date().timeIntervalSince(t) }
        }
        return nil
    }

    private static func ready(_ w: WKWebView) async -> Bool {
        ((try? await w.evaluateJavaScript("location.host === 'soundcloud.com' && document.readyState === 'complete' ? document.scripts.length : 0")) as? Int ?? 0) >= 3
    }

    // MARK: The app's own parts together

    /// The first start in a closed network: the window and a cover hang, the look finds the way, everything goes on by itself.
    /// The real window controller, never shown.
    private static func app() async {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".accesstest") == true else { check(false, "only for a copy with its own settings (bundle id …accesstest)"); return }
        let doors = AccessWorld.real(.either, closed)
        guard let shut = GoBetween(doors, way: .none) else { check(false, "no door"); return }
        var saved: String?, said: [String] = []
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("access-live.txt")
        // This Mac's own network is open, so the closed one is made of parts: the app's downloads go through a door that helps
        // nobody, and the window hangs at a page of this computer that never answers.
        guard let mute = LocalDoor("pretend", serve: { l in while case .bytes = l.read(4096) {} }) else { check(false, "no door"); return }
        WKWebsiteDataStore.default().proxyConfigurations = []
        Net.use(port: shut.port)
        let c = MainWindowController(access: SiteAccess(doors: { doors }, load: { saved }, save: { saved = $0 }, systemProxy: { false }, logFile: log, lookAt: { d, notes, early in
            for _ in 0..<60 where mute.connections == 0 { usleep(50_000) }          // the page hangs first
            return AccessProbe.look(d, notes, early: early)
        })), t = Date()
        c.startAccess()
        let notice = c.access.notice
        c.access.notice = { said.append($0); notice($0, $1) }
        c.webView.load(URLRequest(url: URL(string: "https://page.localhost:\(mute.port)/")!))
        let cover = Task { () -> Int? in
            ((try? await Net.data(from: URL(string: "https://i1.sndcdn.com/")!))?.1 as? HTTPURLResponse)?.statusCode
        }
        await until(3) { mute.connections > 0 }
        check(mute.connections > 0 && c.webView.isLoading, "first start: the page hangs")
        await untilAsync(20) { c.access.active }
        check(c.access.active, "first start: help on after \(time(t))")
        await untilAsync(15) { await ready(c.webView) }
        check(await ready(c.webView), "first start: the page opened by itself after \(time(t))")
        check(await cover.value != nil, "first start: a cover that hung came after \(time(t))")
        await untilAsync(15) { c.access.report.state == .helped }
        check(c.access.report == .init(mode: .auto, state: .helped, covers: true) && AccessMemory(text: saved).way == .both, "first start: \(c.access.report.state), remembered")
        check(said == ["SoundQuar нашёл доступ к SoundCloud."], "first start: said \(said)")
        check((try? await c.api.get("/search/tracks?q=ambient&limit=3")) != nil, "data through the page after \(time(t))")
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        check(text.contains("closed, helps: both") && !text.contains("https:") && text.range(of: #"\d+\.\d+\.\d+\.\d+"#, options: .regularExpression) == nil, "the log has no addresses")
        try? FileManager.default.removeItem(at: log)

    }

    /// The next start, with what the first one remembered; then off and on again.
    private static func nextStart() async {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".accesstest") == true else { check(false, "only for a copy with its own settings (bundle id …accesstest)"); return }
        let doors = AccessWorld.real(.either, closed)
        WKWebsiteDataStore.default().proxyConfigurations = []
        let d = MainWindowController(access: SiteAccess(doors: { doors }, load: { "mode=auto\nway=both" }, save: { _ in }, systemProxy: { false }, logFile: nil)), t2 = Date()
        d.startAccess(); d.load()
        check(d.access.active, "next start: help from the beginning")
        await untilAsync(15) { await ready(d.webView) }
        check(await ready(d.webView), "next start: the page opened after \(time(t2))")
        check(d.access.connections > 0, "next start: it goes through the app (\(d.access.connections) connections)")
        // off and on again without a restart
        d.access.setMode(.off)
        check(!d.access.active && Net.stream(URL(string: "https://i1.sndcdn.com/a")!).host == "i1.sndcdn.com", "off works at once")
        check(await open(d.webView, "/discover", limit: 15) != nil, "off: the page opens as in any program")
        d.access.setMode(.always)
        let back = await open(d.webView, "/discover", limit: 15)
        check(back != nil, "always: the page opens with help again: \(back.map { String(format: "%.2f s", $0) } ?? "did not open"), \(d.access.connections) connections")
    }

    /// Doors of this process that wait for callers (from `lsof`).
    private static func listening() async -> [String] {
        await waiting {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            p.arguments = ["-nP", "-a", "-p", "\(ProcessInfo.processInfo.processIdentifier)", "-iTCP", "-sTCP:LISTEN", "-Fn"]
            p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return ["lsof did not run"] }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return text.split(separator: "\n").filter { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
        }
    }

    /// An open network (this Mac's own): "auto" starts nothing and the start is as quick as without the feature.
    private static func openNetwork() async {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".accesstest") == true else { check(false, "only for a copy with its own settings (bundle id …accesstest)"); return }
        var pages: [String: [Double]] = ["auto": [], "off": []], calls: [Double] = []
        for i in 0..<22 {
            let mode = (i + i / 2) % 2 == 0 ? "auto" : "off"               // which goes first changes every time
            WKWebsiteDataStore.default().proxyConfigurations = []
            let c = MainWindowController(access: SiteAccess(load: { "mode=\(mode)" }, save: { _ in }, systemProxy: { false }, logFile: nil))
            let t = Date()
            c.startAccess()
            if mode == "auto" { calls.append(Date().timeIntervalSince(t) * 1000) }
            c.load()
            await untilAsync(15) { await ready(c.webView) }
            let took = Date().timeIntervalSince(t)
            if i > 1 { pages[mode]!.append(took) }                      // the first two warm up the connections
            await until(10) { c.access.report.state != .checking }
            if mode == "auto", i == 0 {
                await until(10) { c.access.report.state != .checking }
                check(c.access.report.state == .open && !c.access.active, "auto in an open network: \(c.access.report.state), nothing turned on")
                let l = await listening()
                check(l.isEmpty, "auto in an open network: no door is open \(l)")
            }
        }
        func middle(_ a: [Double]) -> Double { a.sorted()[a.count / 2] }
        check((calls.max() ?? 99) < 20, "auto adds to the start at most \(String(format: "%.1f", calls.max() ?? 0)) ms")
        let a = middle(pages["auto"]!), b = middle(pages["off"]!)
        check(a < b + 0.3, "the page opens in \(String(format: "%.2f", a)) s with auto, \(String(format: "%.2f", b)) s without the feature (\(pages["auto"]!.count) times each)")

        // turned on: doors only on this computer
        let c = MainWindowController(access: SiteAccess(load: { "mode=always" }, save: { _ in }, systemProxy: { false }, logFile: nil))
        c.startAccess(); c.load()
        await untilAsync(15) { await ready(c.webView) }
        _ = Net.stream(URL(string: "https://cf-media.sndcdn.com/a")!)
        let l = await listening()
        check(!l.isEmpty && l.allSatisfy { $0.hasPrefix("127.0.0.1:") }, "turned on: \(l.count) doors, all on 127.0.0.1")
    }

    /// The site itself hangs as it does in a closed network: not proxied, connected, no answer. After the switch the window must ask
    /// the go-between for it, although WebKit would rather wait for the old connection. (The host is a name of this computer.)
    private static func hanging(after wait: Double) async {
        final class Asked: @unchecked Sendable { let lock = NSLock(); private var list: [String] = []; func add(_ s: String) { lock.withLock { list.append(s) } }; var first: String? { lock.withLock { list.first } } }
        let asked = Asked()
        guard let mute = LocalDoor("pretend", serve: { l in while case .bytes = l.read(4096) {} }),
              let door = LocalDoor("pretend", serve: { l in if let h = l.readHead(max: 8192) { asked.add(h) } }) else { check(false, "no door"); return }
        let store = WKWebsiteDataStore.default()
        store.proxyConfigurations = []
        let c = MainWindowController(access: SiteAccess(doors: { AccessWorld.world().0 }, load: { "mode=off" }, save: { _ in }, systemProxy: { false }, logFile: nil,
                                                        lookAt: { _, _, _ in .closed(way: .both, covers: true) }))
        c.sitePage = URL(string: "https://page.localhost:\(mute.port)/")!
        c.startAccess()
        c.access.onSwitch = { store.proxyConfigurations = $0 == nil ? [] : [Fetch.proxy(door.port)] }
        c.load()
        await until(3) { mute.connections > 0 }
        try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        check(mute.connections > 0 && c.webView.isLoading, "off, and the page hangs for \(wait) s")
        let t = Date()
        c.access.setMode(.always)
        await until(12) { asked.first != nil }
        check(asked.first?.hasPrefix("CONNECT page.localhost") == true, "turned on in Settings: the window asks the go-between after \(time(t))")
    }

    private static func untilAsync(_ limit: Double, _ done: () async -> Bool) async {
        let end = Date(timeIntervalSinceNow: limit)
        while !(await done()), Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
    }

    private static func site() async {
        let doors = AccessWorld.real(.either, closed)
        for way in [Way.none, .packets, .records] {
            guard let g = GoBetween(doors, way: way) else { check(false, "no door"); return }
            let w = window(g.port)
            let t = await open(w, "/discover", limit: 4)
            check(t == nil, "the pretend provider closes the site: \(way)")
        }
        guard let g = GoBetween(doors, way: .both) else { check(false, "no door"); return }
        var times: [Double] = [], failed = 0
        for i in 0..<20 {
            let w = window(g.port)                                  // every time a new window that remembers nothing
            if let t = await open(w, i % 2 == 0 ? "/discover" : "/search/sounds?q=ambient", limit: 15) { times.append(t) } else { failed += 1 }
        }
        times.sort()
        check(failed == 0 && (times.last ?? 99) < 5, "the site opened \(times.count) times of 20, usually \(String(format: "%.2f", times.isEmpty ? 0 : times[times.count / 2])) s, longest \(String(format: "%.2f", times.last ?? 0)) s")
        check(g.connections < 200, "connections at once at the end: \(g.connections)")
    }

    // MARK: Data, covers, waveforms and the sound

    private static func sound() async {
        let doors = AccessWorld.real(.either, closed)
        guard let g = GoBetween(doors, way: .both) else { check(false, "no door"); return }
        g.warmUp()
        let w = window(g.port), api = SCApi()
        api.attach(to: w)
        check(await open(w, "/discover", limit: 15) != nil, "the site opened")
        Net.use(port: g.port)
        var list: [[String: Any]] = []
        for q in ["ambient%20mix&limit=50", "2011%20remix&limit=50", "podcast&limit=50", "demo%20tape&limit=50", "live%20set%202009&limit=50", "piano&limit=50"] { list += (try? await api.get("/search/tracks?q=" + q) as? [String: Any])?["collection"] as? [[String: Any]] ?? [] }
        check(!list.isEmpty, "search: \(list.count) tracks")
        var kinds: [String: Int] = [:]
        for t in list { for one in StreamPick.transcodings(of: t) { kinds["\(one.proto) \(one.preset)\(one.snipped ? " (preview)" : "")", default: 0] += 1 } }
        print("     kinds of streams the site offers: " + kinds.sorted { $0.value > $1.value }.map { "\($0.key): \($0.value)" }.joined(separator: ", "))
        // rare kinds first
        list.sort { a, b in func r(_ t: [String: Any]) -> Bool { StreamPick.transcodings(of: t).contains { $0.proto == "progressive" || $0.preset.hasPrefix("mp3") } }; return r(a) && !r(b) }
        // covers and waveforms, all at once as a page does
        let covers = list.compactMap { ($0["artwork_url"] as? String).flatMap(URL.init(string:)) }, waves = list.compactMap { ($0["waveform_url"] as? String).flatMap(URL.init(string:)) }
        let t = Date()
        let got = await withTaskGroup(of: Bool.self) { group -> Int in
            for u in covers + waves { group.addTask { ((try? await Net.data(from: u))?.1 as? HTTPURLResponse)?.statusCode == 200 } }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        check(got == covers.count + waves.count, "\(covers.count) covers and \(waves.count) waveforms: \(got) came in \(time(t))")

        var played: [String: Int] = [:]
        for track in list {
            for one in StreamPick.transcodings(of: track) where !one.snipped && StreamPick.rank(one) != nil && played[one.proto + one.preset, default: 0] < 1 {
                guard let r = try? await api.get(StreamPick.requestURL(one, authorization: track["track_authorization"] as? String)) as? [String: Any],
                      let url = (r["url"] as? String).flatMap(URL.init(string:)), Doors.isOurs(url.host ?? "") else { continue }
                played[one.proto + one.preset, default: 0] += 1
                let name = "\(one.proto) \(one.preset) from \(url.host ?? "?")"
                check(Net.stream(url).host == "127.0.0.1", "\(name): goes through the app")
                let p = NativePlayer(), t = Date()
                p.setVolume(0)
                p.load { url }
                await until(20) { p.position > 0.4 || p.status.isOver }
                let started = Date().timeIntervalSince(t)
                await until(6) { p.position > 3 || p.status.isOver }
                check(p.position > 3 && p.duration > 20, "\(name): plays, sound after \(String(format: "%.2f", started)) s, \(Int(p.duration)) s long (\(p.status))")
                let to = p.duration * 0.6, t2 = Date()
                p.seek(to: to)
                await until(15) { p.position > to + 1 || p.status.isOver }
                check(p.position > to + 1 && p.position < to + 6, "\(name): jumps to \(Int(to)) s and goes on after \(time(t2)) (\(p.status))")
                p.stop()
                // the same stream without the go-between, to compare
                Net.use(port: nil)
                let direct = NativePlayer(), t3 = Date()
                direct.setVolume(0)
                direct.load { url }
                await until(20) { direct.position > 0.4 || direct.status.isOver }
                print("     without the go-between: sound after \(time(t3)) (\(direct.status))")
                direct.stop()
                Net.use(port: g.port)
            }
            if played.count >= 7 { break }
        }
        check(["hlsaac_160k", "hlsaac_96k"].allSatisfy { played[$0] != nil } && played.keys.contains { $0.hasPrefix("progressive") }, "kinds of streams played: \(played.keys.sorted().joined(separator: ", "))")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        check(g.connections < 60, "connections left: \(g.connections)")
    }

    private static func until(_ limit: Double, _ done: () -> Bool) async {
        let end = Date(timeIntervalSinceNow: limit)
        while !done(), Date() < end { try? await Task.sleep(nanoseconds: 50_000_000) }
    }
}

private extension NativePlayer.Status {
    var isOver: Bool { if case .failed = self { return true }; return self == .ended }
}
