import Foundation

/// "Access to SoundCloud" (0.13.0): the cut first message, the protected DNS's messages, the go-between against a pretend provider,
/// the memory, the decisions, and the sound's local door. No network: everything happens inside this computer. The real site is
/// checked by `SoundQuar --access-live` (Access/AccessLive.swift).
extension SelfTest {
    @MainActor static func accessCheck() {
        messageCheck()
        dnsCheck()
        raceCheck()
        goBetweenCheck()
        memoryCheck()
        siteAccessCheck()
        streamDoorCheck()
    }

    private static let closed = ["soundcloud.com", "i1.sndcdn.com"]
    private typealias W = AccessWorld

    // MARK: The first message

    private static func messageCheck() {
        for h in ["soundcloud.com", "API-v2.soundcloud.com", "i1.sndcdn.com", "playback.media-streaming.soundcloud.cloud"] { check(Doors.isOurs(h), "access: helped: \(h)") }
        for h in ["accounts.google.com", "notsoundcloud.com", "soundcloud.com.evil.example", "sndcdn.com.", "", "github.com"] { check(!Doors.isOurs(h), "access: left alone: \(h)") }
        for h in ["soundcloud.com", "playback.media-streaming.soundcloud.cloud"] { check(W.name(W.hello(h)) == h, "access: the name is found: \(h)") }
        check(FirstMessage.name(in: W.hello("1.1.1.1")) == nil, "access: an address has no name")
        let whole = W.hello("soundcloud.com")
        for i in 0..<whole.count { _ = FirstMessage.name(in: Array(whole[..<i])) }                       // a cut message never crashes
        for (host, main) in [("soundcloud.com", "soundcloud"), ("api-v2.soundcloud.com", "soundcloud"), ("playback.media-streaming.soundcloud.cloud", "soundcloud"), ("i1.sndcdn.com", "sndcdn")] {
            let b = W.hello(host)
            let has = { (p: [UInt8]) in String(decoding: p, as: Unicode.ASCII.self).contains(main) }
            check(has(b), "access: \(host) stands in the open")
            for way in Way.tried {
                let p = FirstMessage.pieces(b, way)
                check(W.records(p.flatMap { $0 }) == Array(b[5...]), "access: \(host) \(way): the site gets the same message")
                check(p.count == [.packets: 3, .both: 3, .late: 2, .records: 1][way], "access: \(host) \(way): \(p.count) pieces")
                check(!p.contains(where: has), "access: \(host) \(way): no piece has the whole name")
            }
            check(FirstMessage.pieces(b, .none) == [b], "access: \(host): uncut")
        }
        check(FirstMessage.pieces(Array("GET / HTTP/1.1".utf8), .both).count == 1, "access: what is not TLS is not cut")
        check(FirstMessage.pieces(W.hello("1.1.1.1"), .both).count == 3, "access: a message without a name is cut in the middle")
        // the message this Mac really sends
        if let real = realHello("api-v2.soundcloud.com") {
            check(W.name(real) == "api-v2.soundcloud.com", "access: the name is found in this Mac's own message (\(real.count) bytes)")
            let p = FirstMessage.pieces(real, .both)
            check(p.count == 3 && W.records(p.flatMap { $0 }) == Array(real[5...]), "access: this Mac's own message is cut and whole")
        } else { check(false, "access: no first message from this Mac") }
    }

    /// The first message URLSession sends for `host`, caught before it leaves the computer.
    private static func realHello(_ host: String) -> [UInt8]? {
        final class Caught: @unchecked Sendable { let done = DispatchSemaphore(value: 0); var hello: [UInt8]? }
        let c = Caught()
        guard let door = LocalDoor("pretend", serve: { near in
            near.readTimeout(3)
            guard near.readHead(max: 8192) != nil, near.write("HTTP/1.1 200 OK\r\n\r\n") else { return }
            c.hello = GoBetween.firstMessage(near)
            c.done.signal()
        }) else { return nil }
        let s = Fetch.session(through: door.port, timeout: 3)
        s.dataTask(with: URL(string: "https://\(host)/")!).resume()
        _ = c.done.wait(timeout: .now() + 4)
        s.invalidateAndCancel()
        return c.hello
    }

    // MARK: DNS

    private static func dnsCheck() {
        let q = ProtectedDNS.question("a.bc")
        check(q == [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 97, 2, 98, 99, 0, 0, 1, 0, 1], "access dns: a question is laid out as the RFC says")
        var m = q; m[2] = 0x81; m[3] = 0x80; m[7] = 3
        m += [0xC0, 12, 0, 5, 0, 1, 0, 0, 0, 9, 0, 4, 1, 120, 0xC0, 14]                       // a.bc is another name for x.bc
        for last in [UInt8(7), 8] { m += [1, 120, 0xC0, 14, 0, 1, 0, 1, 0, 0, 0, 9, 0, 4, 10, 0, 0, last] }
        check(ProtectedDNS.answers(m) == [IPAddress(10, 0, 0, 7), IPAddress(10, 0, 0, 8)], "access dns: addresses behind another name")
        for cut in 0..<m.count { _ = ProtectedDNS.answers(Array(m[..<cut])) }                  // a cut message never crashes
        check(ProtectedDNS.answers(Array(m.dropLast())) == nil, "access dns: a cut answer is refused")
        m[3] = 0x83
        check(ProtectedDNS.answers(m) == nil, "access dns: \"no such name\"")
        for s in ["127.0.0.1", "0.0.0.0", "10.1.2.3", "192.168.1.1", "172.16.0.1", "169.254.1.1", "100.64.0.1", "::1", "::", "::ffff:127.0.0.1", "::ffff:10.0.0.1"] { check(IPAddress(s)?.isStub == true, "access dns: stub \(s)") }
        for s in ["18.238.158.118", "100.128.0.1", "172.32.0.1", "198.18.0.5", "2606:4700::1111"] { check(IPAddress(s)?.isStub == false, "access dns: real \(s)") }
        for s in ["", "1.2.3", "1.2.3.4.5", "soundcloud.com", "1.2.3.256"] { check(IPAddress(s) == nil, "access dns: not an address: \(s)") }
        check(IPAddress("1.2.3.4")?.description == "1.2.3.4" && IPAddress("2606:4700::1111")?.description == "2606:4700::1111", "access dns: written back")
    }

    private static func raceCheck() {
        func job(_ ms: UInt32, _ out: Int?) -> @Sendable () -> Int? { { usleep(ms * 1000); return out } }
        var t = Date()
        check(race([job(3000, 1), job(10, 2)], gap: 0.1) == 2 && Date().timeIntervalSince(t) < 1, "access race: a silent first one costs only the gap")
        t = Date()
        check(race([job(0, nil), job(0, nil), job(0, 3)], gap: 5) == 3 && Date().timeIntervalSince(t) < 2, "access race: a failed one hands over at once")
        check(race([job(200, 1), job(0, nil)], gap: 0.02) == 1, "access race: a late one still counts")
        check(race([job(0, nil), job(50, nil)], gap: 0.01) == nil && race([] as [@Sendable () -> Int?], gap: 0.01) == nil, "access race: nobody wins")
    }

    // MARK: The go-between

    private enum Visit: Equatable { case hi(String), refused(String), silence, closed }

    private static func say(_ port: UInt16, _ line: String) -> (Line, String)? {
        guard let s = Wire.dial(IPAddress(127, 0, 0, 1), port: port, timeout: 2) else { return nil }
        s.readTimeout(2.5)
        s.write("\(line)\r\nHost: x\r\n\r\n")
        return (s, s.readHead(max: 8192)?.components(separatedBy: "\r\n").first ?? "")
    }
    /// Goes to the site as a window does.
    private static func visit(_ g: GoBetween, _ host: String, says name: String? = nil) -> (Visit, Line?) {
        guard let (s, status) = say(g.port, "CONNECT \(host):443 HTTP/1.1") else { return (.closed, nil) }
        guard status.contains(" 200 ") else { return (.refused(status), nil) }
        s.write(W.hello(name ?? host))
        var said = ""
        while !said.hasSuffix(";") {
            switch s.read(1) {
            case .bytes(let b): said += String(decoding: b, as: UTF8.self)
            case .silence: return (.silence, s)
            default: return (.closed, s)
            }
        }
        return (.hi(said), s)
    }
    private static func open(_ doors: Doors, _ way: Way) -> GoBetween { GoBetween(doors, way: way, silence: 0.4)! }
    private static func took(_ body: () -> Void) -> TimeInterval { let t = Date(); body(); return Date().timeIntervalSince(t) }

    private static func goBetweenCheck() {
        let good: @Sendable (String) -> [IPAddress] = { _ in [W.good] }
        let hi = Visit.hi("hi soundcloud.com;")

        // the site gets the whole message, and five megabytes pass both ways unchanged
        for way in Way.allCases {
            let g = open(W.world(secure: good).0, way)
            let (v, s) = visit(g, "soundcloud.com")
            check(v == hi, "access: \(way): the site has read the name (\(v))")
            guard way == .both, let s else { continue }
            let sent = (0..<5_000_000).map { UInt8(truncatingIfNeeded: $0 * 7 + $0 / 251) }
            inBackground("pretend") { s.write(sent) }
            s.readTimeout(10)
            check(s.readExact(sent.count) == sent, "access: five megabytes pass both ways unchanged")
        }

        // which way gets past which provider (all rows at once); columns: as it is, packets, records, both
        let table: [(W.Reads, [Bool])] = [(.nothing, [true, true, true, true]), (.packet, [false, true, true, true]), (.firstRecord, [false, false, true, true]),
                                          (.either, [false, false, false, true]), (.all, [false, false, false, false])]
        final class Rows: @unchecked Sendable { let lock = NSLock(); var wrong: [String] = [] }
        let rows = Rows(), g = DispatchGroup()
        for (reads, row) in table {
            for (way, passes) in zip([Way.none, .packets, .records, .both], row) {
                g.enter()
                inBackground("pretend") {
                    let d = open(W.world(reads, closed, secure: good).0, way)
                    let one = visit(d, "soundcloud.com").0 == hi, other = visit(d, "api-v2.soundcloud.com").0 == .hi("hi api-v2.soundcloud.com;")
                    if one != passes || !other { rows.lock.withLock { rows.wrong.append("\(reads) \(way)") } }
                    g.leave()
                }
            }
        }
        g.wait()
        check(rows.wrong.isEmpty, "access: which way gets past which provider \(rows.wrong)")

        // a changed way works at once
        do {
            let d = open(W.world(.either, closed, secure: good).0, .packets)
            check(visit(d, "soundcloud.com").0 != hi, "access: this way does not help")
            d.way = .both
            check(visit(d, "soundcloud.com").0 == hi, "access: a changed way works at once")
        }
        // the way helps at the first try: every further one would cost the window seconds of silence
        do {
            let (d, asked) = W.world(.either, closed, secure: good), t = Date()
            check(visit(open(d, .both), "soundcloud.com").0 == hi && asked.count("dial") == 1 && Date().timeIntervalSince(t) < 0.35, "access: helps at the first try (\(asked.count("dial")) connections)")
        }
        // also for a page that hangs already: its next try goes in the new way
        do {
            let d = open(W.world(.either, closed, secure: good).0, .none)
            inBackground("pretend") { usleep(200_000); d.way = .both }
            check(visit(d, "soundcloud.com").0 == hi, "access: a page that hangs gets the new way")
        }
        // a silent, broken or absent server is replaced without the window noticing
        for (name, bad, limit) in [("silent", [W.mute, W.good], 1.5), ("broken", [W.rude, W.good], 1.0), ("absent", [W.dead, W.dead, W.good], 1.0)] {
            let (d, asked) = W.world(secure: { _ in bad })
            let g = open(d, .both)
            var v = Visit.closed
            let t = took { v = visit(g, "soundcloud.com").0 }
            check(v == hi && t < limit, "access: a \(name) server is replaced (\(v), \(String(format: "%.2f", t)) s)")
            asked.clear()
            if name == "silent" { check(visit(g, "soundcloud.com").0 == hi && asked.first == "dial \(W.good):443", "access: the next connection knows which server is alive") }
        }
        // every server is silent: the window is not cut off, and nothing is left behind when it goes
        do {
            let (d, asked) = W.world(secure: { _ in [W.mute] })
            let g = open(d, .both)
            var s = say(g.port, "CONNECT soundcloud.com:443 HTTP/1.1")
            s?.0.write(W.hello("soundcloud.com"))
            s?.0.readTimeout(1.8)
            check(s?.0.read(1) == .silence && asked.count("dial") == GoBetween.tries, "access: silence: \(asked.count("dial")) tries, the window decides how long to wait")
            s = nil
            _ = took { let end = Date() + 3; while g.connections > 0, Date() < end { usleep(10_000) } }
            check(g.connections == 0, "access: a window that has gone leaves no connection")
            let live = open(W.world(secure: good).0, .both)
            var line = visit(live, "soundcloud.com").1
            check(line != nil && live.connections == 1, "access: one connection is open")
            line = nil
            let end = Date() + 3; while live.connections > 0, Date() < end { usleep(10_000) }
            check(live.connections == 0, "access: nor one that worked")
        }
        // an answer of the ordinary DNS is not kept; the protected one's is
        do {
            final class Shut: @unchecked Sendable { let lock = NSLock(); var on = true }
            let shut = Shut(), names = GoBetween.Names()
            let (d, _) = W.world(dns: good, secure: { _ in shut.lock.withLock { shut.on } ? [] : [W.good2] })
            check(names.addresses("soundcloud.com", d) == [W.good] && (names.goodFor("soundcloud.com") ?? 99) <= 5, "access: an answer of the ordinary DNS is doubtful")
            shut.lock.withLock { shut.on = false }
            names.forget("soundcloud.com")
            check(names.addresses("SoundCloud.com", d) == [W.good2] && (names.goodFor("soundcloud.com") ?? 0) > 500, "access: the protected one's answer is kept")
        }
        // the provider's DNS is not believed
        do {
            let lie: @Sendable (String) -> [IPAddress] = { _ in [IPAddress(127, 0, 0, 1), IPAddress(10, 0, 0, 7)] }
            var (d, asked) = W.world(dns: lie, secure: good)
            check(visit(open(d, .both), "soundcloud.com").0 == hi && asked.count("dns") == 0, "access: the ordinary DNS is not even asked")
            (d, asked) = W.world(dns: lie)
            check(visit(open(d, .both), "soundcloud.com").0 == .refused("HTTP/1.1 502 Bad Gateway") && asked.count("dial") == 0, "access: a stub address is refused")
            check(visit(open(W.world(dns: good).0, .both), "soundcloud.com").0 == hi, "access: a real address of the ordinary DNS is used when there is no other")
        }
        // other sites pass as they are (this provider would let a cut message through)
        do {
            let (d, asked) = W.world(.packet, ["accounts.google.com"], dns: good)
            let g = open(d, .both)
            check(visit(g, "accounts.google.com").0 != .hi("hi accounts.google.com;"), "access: another site's message is not cut")
            check(visit(g, "www.google.com").0 == .hi("hi www.google.com;") && asked.count("secure") == 0, "access: another site is reached as usual")
        }
        // the window asks for an address it has found by itself: the name in its first message counts
        do {
            let (d, asked) = W.world(.either, closed, secure: good), t = Date()
            for ip in ["198.51.100.99", "127.0.0.1", "[2001:db8::7]"] { check(visit(open(d, .both), ip, says: "soundcloud.com").0 == hi, "access: \(ip) with SoundCloud's name gets the help") }
            check(asked.count("dial \(W.good)") == 3 && asked.count("dial") == 3 && Date().timeIntervalSince(t) < 1, "access: \(asked.count("dial")) connections, all to its real address")
            asked.clear()
            check(visit(open(d, .both), "\(W.good)", says: "www.google.com").0 == .hi("hi www.google.com;") && asked.count("secure") == 0 && asked.first == "dial \(W.good):443", "access: an address with another name is passed as it is")
        }
        // only https, and never back into this computer
        do {
            let (d, asked) = W.world(dns: { _ in [IPAddress(127, 0, 0, 1), IPAddress("::1")!, IPAddress("::ffff:127.0.0.1")!] }, secure: good)
            let g = open(d, .both)
            for (line, status) in [("CONNECT soundcloud.com:80 HTTP/1.1", "403"), ("CONNECT 192.168.1.1:22 HTTP/1.1", "403"), ("GET http://soundcloud.com/ HTTP/1.1", "405"),
                                   ("CONNECT soundcloud.com HTTP/1.1", "400"), ("CONNECT :443 HTTP/1.1", "400"), ("CONNECT a/b?c:443 HTTP/1.1", "400"), ("hello", "405"),
                                   ("CONNECT localhost:443 HTTP/1.1", "502")] {
                let got = say(g.port, line)?.1 ?? "nothing"
                check(got.hasPrefix("HTTP/1.1 \(status)"), "access: \(line): \(got)")
            }
            for me in ["127.0.0.1", "[::1]", "[::ffff:127.0.0.1]"] { check(visit(g, me, says: "example.com").0 == .closed, "access: \(me): nowhere to go") }
            check(asked.count("dial") == 0, "access: nothing was dialled for them")
            check(say(g.port, "CONNECT \(String(repeating: "a", count: 9000)):443 HTTP/1.1")?.1 == "", "access: an endless request is dropped")
        }
        // it listens on this computer only, and stops when nobody needs it
        do {
            var g: GoBetween? = open(W.world(secure: good).0, .both)
            let port = g!.port
            for me in ownAddresses() { check(Wire.dial(me, port: port, timeout: 1) == nil, "access: not reachable from the network") }
            g = nil
            usleep(300_000)
            check(Wire.dial(IPAddress(127, 0, 0, 1), port: port, timeout: 1) == nil, "access: the door closes")
        }
        // thirty connections at once ask for the address once
        do {
            let (d, asked) = W.world(.either, closed, secure: { _ in usleep(200_000); return [W.good, W.good2] })
            let door = open(d, .both), all = DispatchGroup(), r = Rows()
            for _ in 0..<30 { all.enter(); inBackground("pretend") { if visit(door, "i1.sndcdn.com").0 != .hi("hi i1.sndcdn.com;") { r.lock.withLock { r.wrong.append("x") } }; all.leave() } }
            all.wait()
            check(r.wrong.isEmpty && asked.count("secure") == 1, "access: thirty connections at once (\(r.wrong.count) failed, asked \(asked.count("secure")) times)")
        }
    }

    /// The addresses this Mac has in its networks.
    private static func ownAddresses() -> [IPAddress] {
        var list: UnsafeMutablePointer<ifaddrs>?, out: [IPAddress] = []
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var at = list
        while let a = at?.pointee {
            if let s = a.ifa_addr, s.pointee.sa_family == sa_family_t(AF_INET) {
                s.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in
                    if let ip = withUnsafeBytes(of: p.pointee.sin_addr, { IPAddress(bytes: Array($0)) }), !ip.isOwn { out.append(ip) }
                }
            }
            at = a.ifa_next
        }
        return out
    }

    // MARK: Memory and decisions

    private static func memoryCheck() {
        let m = AccessMemory(mode: .always, way: .late, opened: 2)
        check(AccessMemory(text: m.text) == m && AccessMemory(text: AccessMemory().text) == AccessMemory(), "access memory: what is written is read back")
        for t in [nil, "", "\0\0", "mode=maybe\nway=none\nopened=-1", "way=both both", "opened=99999999999999999999"] { check(AccessMemory(text: t) == AccessMemory(), "access memory: a broken one is a first start") }
        check(AccessMemory().startWith(systemProxy: false) == nil, "access memory: auto starts without help")
        check(AccessMemory(way: .late).startWith(systemProxy: false) == .late, "access memory: auto starts with what helped")
        check(AccessMemory(way: .late).startWith(systemProxy: true) == nil, "access memory: a system proxy is left alone")
        check(AccessMemory(mode: .always).startWith(systemProxy: true) == .both, "access memory: always")
        check(AccessMemory(mode: .off, way: .both).startWith(systemProxy: false) == nil, "access memory: off")
        var a = AccessMemory()
        a.learn(.open); check(a == AccessMemory(), "access memory: an open network is remembered as nothing")
        a.learn(.closed(way: .both, covers: true)); check(a.way == .both, "access memory: the way that helped")
        a.learn(.open); a.learn(.open); a.learn(.closed(way: .both, covers: true)); check(a.opened == 0, "access memory: counting starts anew")
        a.learn(.open); a.learn(.offline); a.learn(.open); check(a.way == .both, "access memory: two open starts are not enough")
        a.learn(.closed(way: nil, covers: false)); check(a.way == .both && a.opened == 0, "access memory: a way that worked is not forgotten")
        for _ in 0..<3 { a.learn(.open) }
        check(a.way == nil && a.opened == 0, "access memory: dropped after three open starts in a row")
        check(!AccessMemory.systemProxy(["HTTPSEnable": 0, "ProxyAutoDiscoveryEnable": 1]) && !AccessMemory.systemProxy([:]) && AccessMemory.systemProxy(["HTTPSEnable": 1]) && AccessMemory.systemProxy(["ProxyAutoConfigEnable": 1]),
              "access memory: the system proxy")
    }

    /// The controller with invented looks: when the help goes on and off, what is remembered and said.
    @MainActor private static func siteAccessCheck() {
        final class Plan: @unchecked Sendable {
            let lock = NSLock(); var found: [Found] = [], early: Way?, looks = 0
            func next() -> (Found, Way?) { lock.withLock { looks += 1; return (found.count > 1 ? found.removeFirst() : found[0], early) } }
        }
        final class Box { var saved: String?, ports: [UInt16?] = [], reachable = 0, said: [String] = [] }
        func make(_ saved: String?, _ found: [Found], early: Way? = nil, proxy: Bool = false) -> (SiteAccess, Box, Plan) {
            let plan = Plan(), box = Box()
            plan.found = found; plan.early = early
            box.saved = saved
            let a = SiteAccess(doors: { W.world(secure: { _ in [W.good] }).0 }, load: { box.saved }, save: { box.saved = $0 }, systemProxy: { proxy }, logFile: nil, again: 0.05, times: 3,
                               lookAt: { _, _, early in let (f, w) = plan.next(); if let w { early(w) }; usleep(20_000); return f })
            a.onSwitch = { box.ports.append($0) }
            a.onReachable = { box.reachable += 1 }
            a.notice = { t, _ in box.said.append(t) }
            return (a, box, plan)
        }
        let help = Found.closed(way: .both, covers: true)
        // an open network: nothing is touched
        do {
            let (a, b, _) = make(nil, [.open])
            a.start()
            check(a.report.state == .checking && !a.active, "access: first start: looking, no help yet")
            pump(3) { a.report.state == .open }
            check(a.report.state == .open && b.ports.isEmpty && b.said.isEmpty && AccessMemory(text: b.saved) == AccessMemory(), "access: an open network: nothing is switched, nothing is said")
        }
        // a closed one: the help goes on without a restart, before the look is over, and is remembered
        do {
            let (a, b, _) = make(nil, [help], early: .both)
            a.start()
            pump(3) { a.active }
            check(a.active && b.ports.count == 1 && b.ports[0] != nil && b.reachable == 1, "access: closed: the help goes on as soon as it is known")
            pump(3) { a.report.state == .helped }
            check(a.report.state == .helped && AccessMemory(text: b.saved).way == .both, "access: closed: helped and remembered")
            check(b.said == ["SoundQuar нашёл доступ к SoundCloud."], "access: closed: said once \(b.said)")
            // off and on again: at once, through the same door
            a.setMode(.off)
            check(!a.active && b.ports.last! == nil && a.report.state == .off && AccessMemory(text: b.saved).mode == .off, "access: off works at once")
            check(b.reachable == 1, "access: off: the page is left alone")
            a.setMode(.auto)
            check(a.active && b.ports.last! == b.ports[0] && b.reachable == 2, "access: auto turns on what helped before, a page that hangs is told")
            pump(3) { a.report.state == .helped }
            check(b.said.count == 1, "access: nothing more is said")
        }
        // the next start in that network begins with the help
        do {
            let (a, b, _) = make("mode=auto\nway=late\nopened=0", [help])
            a.start()
            check(a.active && b.ports.count == 1, "access: the next start begins with the help")
            pump(3) { a.report.state == .helped }
            check(b.said.isEmpty, "access: and says nothing")
        }
        // it opens by itself again: the help stays for this run, "always" and "auto" differ
        do {
            let (a, b, _) = make("mode=auto\nway=both\nopened=2", [.open])
            a.start(); pump(3) { a.report.state == .spare }
            check(a.report.state == .spare && a.active && AccessMemory(text: b.saved).way == nil, "access: the third open start: forgotten for the next time")
            let (c, d, _) = make(nil, [.open])
            c.setMode(.always)
            check(c.active, "access: always: on at once")
            pump(3) { c.report.state == .spare }
            c.setMode(.auto)
            check(!c.active && d.ports.last! == nil, "access: back to auto in an open network: off")
        }
        // nothing helps; covers do not open; a system proxy; no internet
        do {
            let (a, b, _) = make(nil, [.closed(way: nil, covers: false)])
            a.start(); pump(3) { a.report.state == .nothing }
            check(a.report.state == .nothing && !a.active && b.said.count == 1 && b.reachable == 0, "access: nothing helps: said, not switched")
            let (c, _, _) = make(nil, [.closed(way: .late, covers: false)], early: .late)
            c.start(); pump(3) { c.report.state == .helped }
            check(c.report == .init(mode: .auto, state: .helped, covers: false) && c.report.text.contains("Обложки"), "access: only the site opens")
            let (e, f, p) = make("mode=auto\nway=both\nopened=0", [help], proxy: true)
            e.start(); pump(0.1) { false }
            check(e.report.state == .proxy && !e.active && p.looks == 0 && f.ports.isEmpty, "access: a system proxy: left alone")
            let (g, h, q) = make(nil, [.offline, .offline, .open])
            g.start(); pump(3) { g.report.state == .open }
            check(q.looks == 3 && g.report.state == .open && h.reachable == 1, "access: no internet: looks again (\(q.looks))")
            let (i, _, r) = make(nil, [.offline])
            i.start(); pump(0.6) { false }
            check(r.looks == 3 && i.report.state == .offline, "access: and gives up after a while (\(r.looks))")
        }
        // a choice made while it looks: the old answer is dropped
        do {
            let (a, _, _) = make(nil, [help], early: .both)
            a.start(); a.setMode(.off); pump(0.3) { false }
            check(a.report.state == .off && !a.active, "access: the answer of an old look is dropped")
        }
        for s in SiteAccess.State.allCases {
            let t = SiteAccess.Report(state: s).text.lowercased()
            check(!t.isEmpty && !["vpn", "впн", "блокир", "обход", "—"].contains { t.contains($0) }, "access: the text of \(s)")
        }
    }

    // MARK: The sound's local door

    @MainActor private static func streamDoorCheck() {
        let home = "http://127.0.0.1:5/k/", ours: @Sendable (String) -> Bool = Doors.isOurs
        let base = URL(string: "https://playback.media-streaming.soundcloud.cloud/a/b/playlist.m3u8?sig=1")!
        let list = "#EXTM3U\r\n#EXT-X-MAP:URI=\"init.mp4?x=1\",BYTERANGE=\"5@0\"\r\n#EXTINF:9.9,\nseg/0.m4s?y=~2\nhttps://cf-hls-media.sndcdn.com/m/1.mp3?Policy=a+b/c==\nhttps://example.com/x.ts\n#EXT-X-KEY:METHOD=X,URI=\"skd://k\"\n#EXT-X-ENDLIST\n"
        let out = StreamDoor.rewrite(list, base: base, home: home, helps: ours).components(separatedBy: "\n")
        let back = { (s: String) in StreamDoor.real(path: URLComponents(string: s)?.percentEncodedPath ?? "", key: "k", helps: ours)?.absoluteString }
        check(out.count == 9 && out[0] == "#EXTM3U" && out[7] == "#EXT-X-ENDLIST", "stream door: the playlist keeps its lines")
        check(back(out[1].components(separatedBy: "\"")[1]) == "https://playback.media-streaming.soundcloud.cloud/a/b/init.mp4?x=1" && out[1].hasSuffix(",BYTERANGE=\"5@0\""), "stream door: an address inside a tag")
        check(back(out[3]) == "https://playback.media-streaming.soundcloud.cloud/a/b/seg/0.m4s?y=~2" && out[3].hasSuffix("/0.m4s"), "stream door: a relative address")
        check(back(out[4]) == "https://cf-hls-media.sndcdn.com/m/1.mp3?Policy=a+b/c==", "stream door: a signed address is unchanged")
        check(out[5] == "https://example.com/x.ts" && out[6].contains("skd://k"), "stream door: other addresses stay")
        for bad in ["/x/aGk/n", "/k/aGk/n", "/k/aGk", "/", "/k/\(Data("https://example.com/a".utf8).base64EncodedString())/a", "/k/\(Data("http://soundcloud.com/a".utf8).base64EncodedString())/a",
                    "/k/\(Data("https://soundcloud.com:22/a".utf8).base64EncodedString())/a", "/k/\(Data("file:///etc/hosts".utf8).base64EncodedString())/a"] {
            check(StreamDoor.real(path: bad, key: "k", helps: ours) == nil, "stream door: refused \(bad)")
        }

        // the whole path with an invented SoundCloud: questions, answers, a real AVPlayer
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [PretendMedia.self]
        let tone = toneFile(seconds: 2.0, name: "door")
        defer { try? FileManager.default.removeItem(at: tone) }
        PretendMedia.tone = (try? Data(contentsOf: tone)) ?? Data()
        guard let door = StreamDoor(session: URLSession(configuration: c), helps: ours) else { check(false, "stream door: does not open"); return }
        func ask(_ url: String, _ extra: String = "", path: String? = nil, method: String = "GET") -> (String, [UInt8]) {
            guard let s = Wire.dial(IPAddress(127, 0, 0, 1), port: door.port, timeout: 2) else { return ("", []) }
            s.readTimeout(5)
            s.write("\(method) \(path ?? door.local(URL(string: url)!).path) HTTP/1.1\r\nHost: 127.0.0.1\r\n\(extra)\r\n")
            let head = s.readHead(max: 65_536) ?? ""
            var body: [UInt8] = []
            while case .bytes(let b) = s.read(65_536) { body += b }
            return (head, body)
        }
        let big = ask("https://cf-media.sndcdn.com/big.mp3")
        check(big.0.hasPrefix("HTTP/1.1 200") && big.0.contains("Content-Length: 5000000") && big.1 == [UInt8](PretendMedia.big), "stream door: five megabytes unchanged (\(big.1.count))")
        let part = ask("https://cf-media.sndcdn.com/big.mp3", "Range: bytes=100-199\r\nCookie: secret=1\r\nUser-Agent: Apple\r\n")
        check(part.0.hasPrefix("HTTP/1.1 206") && part.0.contains("Content-Range: bytes 100-199/5000000") && part.1 == [UInt8](PretendMedia.big[100..<200]), "stream door: a part")
        let asked = String(decoding: ask("https://cf-media.sndcdn.com/echo", "Cookie: secret=1\r\nUser-Agent: Apple\r\n").1, as: UTF8.self)
        check(asked.contains("user-agent: Apple") && !asked.contains("secret"), "stream door: only what is needed goes on")
        check(ask("https://cf-media.sndcdn.com/gone").0.hasPrefix("HTTP/1.1 403"), "stream door: an expired address is told")
        check(ask("https://cf-media.sndcdn.com/dead").0.hasPrefix("HTTP/1.1 502"), "stream door: no answer is told")
        check(ask("", path: "/other/aGk/n").0.hasPrefix("HTTP/1.1 404") && ask("https://soundcloud.com/", method: "POST").0.hasPrefix("HTTP/1.1 405"), "stream door: another key, another question")
        let m3u = String(decoding: ask("https://cf-media.sndcdn.com/list.m3u8").1, as: UTF8.self)
        check(m3u.contains("http://127.0.0.1:\(door.port)/") && !m3u.contains("\nhttps://"), "stream door: a playlist leads back to the door")
        let pl = NativePlayer(policy: RetryPolicy(delays: [0.01])); pl.setVolume(0)
        pl.load { door.local(URL(string: "https://cf-media.sndcdn.com/tone.wav")!) }
        pump(8) { pl.status == .ended }
        check(pl.status == .ended && abs(pl.duration - 2) < 0.15, "stream door: AVPlayer plays through it (\(pl.status), \(pl.duration) s)")
        pl.stop()
        pump(2) { door.connections == 0 }
        check(door.connections == 0, "stream door: nothing is left open (\(door.connections))")
        check(Net.stream(URL(string: "https://cf-media.sndcdn.com/a.mp3")!).host == "cf-media.sndcdn.com", "stream door: without help the player gets the address itself")
    }

    /// An invented SoundCloud media server.
    private final class PretendMedia: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var tone = Data()
        static let big = Data((0..<5_000_000).map { UInt8(truncatingIfNeeded: $0 * 13 + $0 / 509) })
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
        override func stopLoading() {}
        override func startLoading() {
            var code = 200, type = "audio/mpeg", headers: [String: String] = ["Accept-Ranges": "bytes"], body = Data()
            switch request.url!.lastPathComponent {
            case "big.mp3": body = Self.big
            case "tone.wav": body = Self.tone; type = "audio/wav"
            case "echo": body = Data((request.allHTTPHeaderFields ?? [:]).map { "\($0.key.lowercased()): \($0.value)" }.joined(separator: "\n").utf8); type = "text/plain"
            case "gone": code = 403
            case "list.m3u8": body = Data("#EXTM3U\n#EXTINF:2,\nhttps://cf-media.sndcdn.com/tone.wav\n#EXT-X-ENDLIST\n".utf8); type = "audio/mpegurl"
            default: client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return
            }
            if let r = request.value(forHTTPHeaderField: "Range"), code == 200 {
                let p = r.replacingOccurrences(of: "bytes=", with: "").split(separator: "-", omittingEmptySubsequences: false)
                let from = Int(p[0]) ?? 0, to = min(p.count > 1 ? Int(p[1]) ?? body.count - 1 : body.count - 1, body.count - 1)
                headers["Content-Range"] = "bytes \(from)-\(to)/\(body.count)"
                body = body.subdata(in: from..<to + 1); code = 206
            }
            headers["Content-Type"] = type; headers["Content-Length"] = "\(body.count)"
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            for i in stride(from: 0, to: body.count, by: 200_000) { client?.urlProtocol(self, didLoad: body.subdata(in: i..<min(i + 200_000, body.count))) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
