import Foundation

/// What a look at the network has found.
enum Found: Equatable, Sendable {
    /// opens without help
    case open
    /// closed; the way that opens it (nil: nothing helped) and whether it opens the covers too
    case closed(way: Way?, covers: Bool)
    /// no internet at all: says nothing about the provider
    case offline
}

/// Looks whether SoundCloud opens from this network, and if not, which way of cutting opens it. Waits for its answers:
/// only for a thread of its own (`inBackground`).
enum AccessProbe {
    /// The page with signing in, and the covers: the two that were closed in the first report from a closed network.
    static let site = "soundcloud.com", covers = "i1.sndcdn.com"
    /// Enough to notice the providers that let the first 16 KB through and then go silent.
    private static let enough = 48 * 1024

    /// What was tried, one line each, for the log the person can send: host names of SoundCloud and results, no addresses.
    final class Notes: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        var lines: [String] { lock.withLock { list } }
        func add(_ host: String, _ how: String, _ since: Date, _ fail: AccessFail?) {
            let line = "\(host) \(how): \(fail?.description ?? "ok"), \(Int(Date().timeIntervalSince(since) * 1000)) ms"
            lock.withLock { list.append(line) }
        }
    }

    private final class Box<T>: @unchecked Sendable { var v: T? }
    private final class Last: @unchecked Sendable {
        private let lock = NSLock()
        private var v = AccessFail.noAddress
        var fail: AccessFail { get { lock.withLock { v } } set { lock.withLock { v = newValue } } }
    }

    /// Any answer with a good certificate: the site itself was reached. nil: reached.
    private static func reach(_ doors: Doors, _ host: String, _ addrs: [IPAddress], _ way: Way) -> AccessFail? {
        let why = Last()
        let done: Bool? = race(addrs.prefix(3).map { ip in
            { @Sendable in
                guard let door = GoBetween(doors, way: way, tries: 1, only: { _ in [ip] }) else { return nil }
                let session = Fetch.session(through: door.port, timeout: Doors.silence)
                defer { session.invalidateAndCancel() }
                var r = URLRequest(url: URL(string: "https://\(host)/")!)
                r.setValue("*/*", forHTTPHeaderField: "Accept")
                switch Fetch.wait(session, r, max: enough) {
                case .success: return true
                case .failure(let f): why.fail = f; return nil
                }
            }
        })
        return done == true ? nil : why.fail
    }

    /// As any program would: the system's DNS, nothing cut.
    private static func plain(_ doors: Doors, _ host: String) -> AccessFail? {
        let addrs = doors.lookup(host)
        if !addrs.isEmpty, addrs.allSatisfy(\.isStub) { return .stub }
        return reach(doors, host, addrs, .none)
    }

    /// Asks about the site and about the covers at the same time.
    private static func both<T>(_ f: @escaping @Sendable (String) -> T) -> (T, T) {
        let box = Box<T>(), g = DispatchGroup()
        g.enter()
        inBackground("access-look") { box.v = f(covers); g.leave() }
        let a = f(site)
        g.wait()
        return (a, box.v!)
    }

    /// The first way that opens the site and the covers; else the first that opens at least the site.
    static func ways(_ doors: Doors, _ notes: Notes) -> (way: Way?, covers: Bool) {
        let (siteAt, coversAt) = both { h in
            let a = doors.secure(h)
            return a.isEmpty ? doors.lookup(h).filter { !$0.isStub } : a
        }
        var half: Way?
        for way in Way.tried {
            let (s, c) = both { h in
                let addrs = h == site ? siteAt : coversAt
                let t = Date()
                var r = reach(doors, h, addrs, way)
                if r != nil, way == .both, !addrs.isEmpty { r = reach(doors, h, addrs, way) }
                notes.add(h, way.rawValue, t, r)
                return r == nil
            }
            if s, c { return (way, true) }
            if s, half == nil { half = way }
        }
        return (half, false)
    }

    /// The whole look. On an open network: one page and one answer of the picture server, and nothing more.
    /// `early` is told the way that helps as soon as it is known, before the second look at the closed ones is over.
    static func look(_ doors: Doors, _ notes: Notes, early: @escaping @Sendable (Way) -> Void = { _ in }) -> Found {
        let once: @Sendable (String) -> Bool = { h in
            let t = Date()
            let r = plain(doors, h)
            notes.add(h, "plain", t, r)
            return r == nil
        }
        let (siteOpen, coversOpen) = both(once)
        if siteOpen, coversOpen { return .open }
        // One failure may be an accident: the closed ones are asked again, and the ways are tried meanwhile.
        final class Again: @unchecked Sendable { var open = false }
        let again = Again(), g = DispatchGroup()
        g.enter()
        inBackground("access-look") {
            usleep(700_000)
            let (a, b) = both { h in (h == site ? siteOpen : coversOpen) || once(h) }
            again.open = a && b
            g.leave()
        }
        let (way, whole) = ways(doors, notes)
        if let way { early(way) }
        g.wait()
        if again.open { return .open }
        if way == nil, !online(doors) { return .offline }
        return .closed(way: way, covers: whole)
    }

    /// Is there internet at all? The update server's address is the only other one the app uses anyway.
    private static func online(_ doors: Doors) -> Bool { !doors.secure(site).isEmpty || plain(doors, "github.com") == nil }
}
