import Foundation

/// Reaches SoundCloud from networks where the provider closes it. Nothing of ours stands on the internet: this small go-between
/// in the app itself (127.0.0.1 only) takes the connections of the site's window, of the covers and of the sound,
/// - asks a protected DNS for SoundCloud's addresses (`ProtectedDNS`), because the provider's own DNS may give false ones;
/// - sends the first message of each connection, the one that names the site, in pieces (`FirstMessage`).
/// Everything after that passes as it is, encrypted between the window and SoundCloud: the go-between cannot read it.
/// It leads to port 443 only and keeps no log: neither names nor contents. The same as site-access/src/relay.rs on Windows.
final class GoBetween: @unchecked Sendable {
    /// Whoever connects says "CONNECT host:443" here.
    var port: UInt16 { door.port }
    private let door: LocalDoor
    private let inside: Inside

    /// How many times the first message is sent anew, to another address, before the window is left to wait by itself.
    static let tries = 3

    /// `only`: every host is helped and its addresses come from here (protected DNS, a look at one server).
    init?(_ doors: Doors, way: Way, silence: TimeInterval = Doors.silence, tries: Int = GoBetween.tries, only: (@Sendable (String) -> [IPAddress])? = nil) {
        let inside = Inside(doors: doors, way: way, silence: silence, tries: tries, only: only)
        guard let door = LocalDoor("site-access", serve: { inside.serve($0) }) else { return nil }
        self.door = door
        self.inside = inside
    }

    /// Works at once, for every connection opened from now on.
    var way: Way {
        get { inside.lock.withLock { inside.way } }
        set { inside.lock.withLock { inside.way = newValue } }
    }
    var connections: Int { door.connections }

    /// Asks for the addresses the app needs first, so the first page does not wait for them.
    func warmUp() {
        for host in ["soundcloud.com", "api-v2.soundcloud.com", "a-v2.sndcdn.com", "i1.sndcdn.com", "wave.sndcdn.com", "playback.media-streaming.soundcloud.cloud"] {
            inBackground("site-access") { [inside] in _ = inside.names.addresses(host, inside.doors) }
        }
    }

    private final class Inside: @unchecked Sendable {
        let doors: Doors, silence: TimeInterval, tries: Int, only: (@Sendable (String) -> [IPAddress])?
        let names = Names()
        let lock = NSLock()
        var way: Way
        init(doors: Doors, way: Way, silence: TimeInterval, tries: Int, only: (@Sendable (String) -> [IPAddress])?) {
            (self.doors, self.way, self.silence, self.tries, self.only) = (doors, way, silence, tries, only)
        }

        func serve(_ near: Line) {
            near.readTimeout(15)
            guard let head = near.readHead(max: 8192) else { return }
            func refuse(_ status: String) { near.write("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") }
            var host: String
            switch GoBetween.target(head) {
            case .success(let h): host = h
            case .failure(let r): refuse(r.status); return
            }
            let welcome = "HTTP/1.1 200 Connection established\r\n\r\n"
            // Right after the help is turned on, the window may ask for an address it has found by itself instead of the name
            // (seen in 2 starts of 13). Then the name is read from its first message: SoundCloud gets the help all the same.
            var early: [UInt8]?
            if only == nil, IPAddress(host) != nil {
                guard near.write(welcome), let first = GoBetween.firstMessage(near) else { return }
                early = first
                if let r = FirstMessage.name(in: first) {
                    let name = String(decoding: first[r], as: UTF8.self)
                    if Doors.isOurs(name) { host = name }
                }
            }
            let ours = only != nil || Doors.isOurs(host)
            var addrs = addresses(host, ours)
            var far = connect(addrs)
            if far == nil, ours, only == nil, !addrs.isEmpty {
                names.forget(host)                          // all of them silent: perhaps the site has moved
                addrs = addresses(host, ours)
                far = connect(addrs)
            }
            guard var (line, ip) = far else { if early == nil { refuse("502 Bad Gateway") }; return }
            if early == nil { guard near.write(welcome) else { return } }
            if let early, !ours { guard line.write(early) else { return } }
            if ours {
                guard let hello = early ?? GoBetween.firstMessage(near) else { return }
                // Every try goes in the way chosen by then: a page that hangs gets the better one as soon as it is found.
                // Nothing has come back to the window yet, so a silent or broken connection can be replaced without it noticing.
                for _ in 0..<(hello[0] == 22 ? tries - 1 : 0) {
                    if let answer = firstAnswer(line, hello, lock.withLock { way }) {
                        guard near.write(answer) else { return }
                        pass(near, line)
                        return
                    }
                    names.demote(host, ip)
                    if let i = addrs.firstIndex(of: ip) { addrs.append(addrs.remove(at: i)) }
                    guard let next = connect(addrs) else { return }
                    (line, ip) = next
                }
                // the last one is passed as it is: the window itself decides how long to wait, and its leaving ends the connection
                guard FirstMessage.send(hello, way: lock.withLock { way }, to: line) else { return }
            }
            pass(near, line)
        }

        private func addresses(_ host: String, _ ours: Bool) -> [IPAddress] {
            if let only { return only(host) }
            if ours { return names.addresses(host, doors) }
            let a = IPAddress(host).map { [$0] } ?? doors.lookup(host)
            return a.filter { !$0.isOwn }                   // never a way back into this computer
        }

        private func connect(_ addrs: [IPAddress]) -> (Line, IPAddress)? {
            race(addrs.prefix(4).map { ip in { @Sendable [doors] in doors.dial(ip, 443, Doors.connect).map { ($0, ip) } } })
        }

        /// Sends the first message and waits for the first bytes of the answer; nil: silence, or the connection broke.
        private func firstAnswer(_ far: Line, _ hello: [UInt8], _ way: Way) -> [UInt8]? {
            guard FirstMessage.send(hello, way: way, to: far) else { return nil }
            far.readTimeout(silence)
            guard case .bytes(let b) = far.read(16 * 1024) else { return nil }
            far.readTimeout(0)
            return b
        }

        private func pass(_ near: Line, _ far: Line) {
            near.readTimeout(0)
            let back = DispatchGroup()
            back.enter()
            // the site has said everything: the window reads the rest and closes its side by itself
            inBackground("site-access") { Line.copy(from: far, to: near); near.endWriting(); back.leave() }
            Line.copy(from: near, to: far)
            far.hangUp()                                    // the window has gone: nobody is left to read for
            back.wait()
        }
    }

    struct Refusal: Error { let status: String }

    /// "CONNECT host:443 HTTP/1.1": the host, or the status to refuse with.
    static func target(_ head: String) -> Result<String, Refusal> {
        let words = (head.components(separatedBy: "\r\n").first ?? "").split(separator: " ", omittingEmptySubsequences: false)
        guard words.first == "CONNECT" else { return .failure(Refusal(status: "405 Method Not Allowed")) }
        guard words.count > 1, let colon = words[1].lastIndex(of: ":") else { return .failure(Refusal(status: "400 Bad Request")) }
        let host = words[1][..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let plain = !host.isEmpty && host.utf8.count < 254 && host.utf8.allSatisfy { c in
            (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || ".-_:".utf8.contains(c)
        }
        guard plain else { return .failure(Refusal(status: "400 Bad Request")) }
        guard words[1][words[1].index(after: colon)...] == "443" else { return .failure(Refusal(status: "403 Forbidden")) }
        return .success(host)
    }

    /// The first TLS record, whole. Not TLS: whatever has come, to be passed as it is.
    static func firstMessage(_ near: Line) -> [UInt8]? {
        guard case .bytes(var b) = near.read(5) else { return nil }
        if b[0] != 22 { return b }
        if b.count < 5 { guard let rest = near.readExact(5 - b.count) else { return nil }; b += rest }
        guard let rest = near.readExact(Int(b[3]) << 8 | Int(b[4])) else { return nil }
        return b + rest
    }

    /// SoundCloud's addresses, each name asked for by one connection while the others wait for its answer.
    final class Names: @unchecked Sendable {
        /// An address is asked for again after this time.
        static let fresh: TimeInterval = 600
        /// An answer of the system's DNS may be the provider's lie, so it is believed only until the protected one is tried again.
        static let doubtful: TimeInterval = 5

        private final class Slot: @unchecked Sendable { let lock = NSLock(); var known: (addresses: [IPAddress], until: Date)? }
        private let lock = NSLock()
        private var slots: [String: Slot] = [:]
        private func slot(_ host: String) -> Slot {
            let h = host.lowercased()
            return lock.withLock {
                if let s = slots[h] { return s }
                let s = Slot()
                slots[h] = s
                return s
            }
        }

        func addresses(_ host: String, _ doors: Doors) -> [IPAddress] {
            let slot = slot(host)
            slot.lock.lock()
            defer { slot.lock.unlock() }
            if let k = slot.known, Date() < k.until { return k.addresses }
            var goodFor = Self.fresh
            var found = doors.secure(host)
            if found.isEmpty {
                // the protected servers are shut: the last known answer, else whatever the system says, unless it is a stub
                if let k = slot.known { return k.addresses }
                found = doors.lookup(host).filter { !$0.isStub }
                goodFor = Self.doubtful
            }
            if !found.isEmpty { slot.known = (found, Date(timeIntervalSinceNow: goodFor)) }
            return found
        }
        /// How long the known answer is still good (for the tests).
        func goodFor(_ host: String) -> TimeInterval? {
            let s = slot(host)
            return s.lock.withLock { s.known?.until.timeIntervalSinceNow }
        }
        /// This address did not answer: the next connection starts with another one.
        func demote(_ host: String, _ bad: IPAddress) {
            let s = slot(host)
            s.lock.withLock {
                if let i = s.known?.addresses.firstIndex(of: bad), let x = s.known?.addresses.remove(at: i) { s.known?.addresses.append(x) }
            }
        }
        func forget(_ host: String) {
            let s = slot(host)
            s.lock.withLock { s.known = nil }
        }
    }
}
