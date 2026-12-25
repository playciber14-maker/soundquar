import Darwin
import Foundation

/// For the checks only (`--selftest`, `--access-live`): a pretend internet on this computer and a pretend provider that looks at
/// the first message of a connection. The same as site-access/src/world.rs on Windows.
enum AccessWorld {
    /// How the provider reads the name of the site.
    enum Reads: String, CaseIterable, Sendable {
        case nothing
        /// looks for the name inside each packet
        case packet
        /// joins the packets, but reads only the first record
        case firstRecord
        /// joins packets into one record, or records inside one packet, but not both: the provider of the first report
        case either
        /// puts everything together
        case all
    }

    /// The messages inside the TLS records, joined.
    static func records(_ b: [UInt8]) -> [UInt8] {
        var m: [UInt8] = [], i = 0
        while b.count - i >= 5 {
            let n = min(Int(b[i + 3]) << 8 | Int(b[i + 4]), b.count - i - 5)
            m += b[(i + 5)..<(i + 5 + n)]
            i += 5 + n
        }
        return m
    }
    static func asOne(_ m: [UInt8]) -> [UInt8] { [22, 3, 1, UInt8(m.count >> 8 & 255), UInt8(m.count & 255)] + m }
    static func name(_ record: [UInt8]) -> String? { FirstMessage.name(in: record).map { String(decoding: record[$0], as: UTF8.self) } }

    /// The names this provider has read in the packets that have come so far.
    static func readNames(_ packets: [[UInt8]], _ how: Reads) -> [String] {
        let all = packets.flatMap { $0 }
        guard all.count >= 5 else { return [] }
        let first = Array(all.prefix(5 + (Int(all[3]) << 8 | Int(all[4]))))
        let views: [[UInt8]]
        switch how {
        case .nothing: views = []
        case .packet: views = packets
        case .firstRecord: views = [first]
        case .either: views = [first] + packets.filter { $0.count > 5 && $0[0] == 22 }.map { asOne(records($0)) }
        case .all: views = [asOne(records(all))]
        }
        return views.compactMap(name)
    }

    /// Two ends of one connection inside this computer.
    static func pair() -> (Line, Line)? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        guard Wire.withAddress(IPAddress(127, 0, 0, 1), 0, { bind(fd, $0, $1) }) == 0, listen(fd, 1) == 0 else { return nil }
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &n) } }
        guard let one = Wire.dial(IPAddress(127, 0, 0, 1), port: UInt16(bigEndian: a.sin_port), timeout: 2) else { return nil }
        let c = accept(fd, nil, nil)
        return c >= 0 ? (one, Line(fd: c)) : nil
    }

    /// A connection whose other end is behind the provider. When it reads a blocked name, everything goes silent, as in the report.
    static func behind(_ far: Line, _ how: Reads, _ blocked: [String]) -> Line? {
        guard let (mine, near) = pair() else { return nil }
        final class Shut: @unchecked Sendable { let lock = NSLock(); private var v = false; var on: Bool { get { lock.withLock { v } } set { lock.withLock { v = newValue } } } }
        let shut = Shut()
        inBackground("pretend") {
            while case .bytes(let b) = far.read(65_536) { if shut.on || !near.write(b) { break } }
            if !shut.on { near.endWriting() }
        }
        inBackground("pretend") {
            var seen: [[UInt8]] = []
            loop: while case .bytes(let b) = near.read(65_536) {
                if seen.count < 6 {
                    seen.append(b)
                    if readNames(seen, how).contains(where: blocked.contains) {
                        shut.on = true
                        while case .bytes = near.read(65_536) {}        // silence until the other end gives up
                        break loop
                    }
                }
                if !far.write(b) { break }
            }
            far.hangUp()
        }
        return mine
    }

    /// A pretend site: puts the first message together, says "hi <name>;" and repeats everything that comes after.
    static func site() -> Line? {
        guard let (mine, c) = pair() else { return nil }
        inBackground("pretend") {
            var all: [UInt8] = []
            while true {
                guard case .bytes(let b) = c.read(65_536) else { return }
                all += b
                let m = records(all)
                if m.count >= 4, m.count >= 4 + (Int(m[1]) << 16 | Int(m[2]) << 8 | Int(m[3])) { break }
            }
            guard c.write("hi \(name(asOne(records(all))) ?? "nobody");") else { return }
            while case .bytes(let b) = c.read(65_536) { if !c.write(b) { break } }
            c.endWriting()
        }
        return mine
    }

    static let good = IPAddress(203, 0, 113, 1), good2 = IPAddress(203, 0, 113, 2)
    /// accepts and never says a word
    static let mute = IPAddress(203, 0, 113, 3)
    /// breaks off when the first message comes
    static let rude = IPAddress(203, 0, 113, 4)
    /// does not even accept
    static let dead = IPAddress(203, 0, 113, 5)

    /// Collects "dial <address>", "dns <name>" and "secure <name>".
    final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        func add(_ s: String) { lock.withLock { list.append(s) } }
        func count(_ what: String) -> Int { lock.withLock { list.filter { $0.hasPrefix(what) }.count } }
        var first: String? { lock.withLock { list.first } }
        func clear() { lock.withLock { list = [] } }
    }

    /// The pretend internet.
    static func world(_ how: Reads = .nothing, _ blocked: [String] = [], dns: @escaping @Sendable (String) -> [IPAddress] = { _ in [] },
                      secure: @escaping @Sendable (String) -> [IPAddress] = { _ in [] }) -> (Doors, Asked) {
        let asked = Asked()
        return (Doors(
            dial: { ip, port, _ in
                asked.add("dial \(ip):\(port)")
                switch ip {
                case good, good2: return site().flatMap { behind($0, how, blocked) }
                case mute:
                    guard let (mine, c) = pair() else { return nil }
                    inBackground("pretend") { while case .bytes = c.read(4096) {} }
                    return mine
                case rude:
                    guard let (mine, c) = pair() else { return nil }
                    inBackground("pretend") { _ = c.read(1) }
                    return mine
                default: usleep(50_000); return nil
                }
            },
            lookup: { asked.add("dns \($0)"); return dns($0) },
            secure: { asked.add("secure \($0)"); return secure($0) }), asked)
    }

    /// The real internet behind the pretend provider: its DNS lies about the blocked names. `shut`: addresses that do not answer.
    static func real(_ how: Reads, _ blocked: [String], shut: @escaping @Sendable (IPAddress) -> Bool = { _ in false }) -> Doors {
        let dial: @Sendable (IPAddress, UInt16, TimeInterval) -> Line? = { ip, port, timeout in
            if shut(ip) { usleep(100_000); return nil }
            return Wire.dial(ip, port: port, timeout: timeout).flatMap { behind($0, how, blocked) }
        }
        let dns = ProtectedDNS(dial: dial)
        return Doors(dial: dial, lookup: { blocked.contains($0) ? [IPAddress(127, 0, 0, 1)] : Wire.lookup($0) }, secure: { dns.ask($0) })
    }

    /// A first message as a browser sends it, for `host`.
    static func hello(_ host: String) -> [UInt8] {
        func two(_ n: Int) -> [UInt8] { [UInt8(n >> 8 & 255), UInt8(n & 255)] }
        func ext(_ kind: Int, _ body: [UInt8]) -> [UInt8] { two(kind) + two(body.count) + body }
        let name = Array(host.utf8)
        let exts = ext(0x2A2A, []) + ext(23, []) + (IPAddress(host) == nil ? ext(0, two(name.count + 3) + [0] + two(name.count) + name) : [])
            + ext(43, [4, 3, 4, 3, 3]) + ext(51, two(1220) + (0..<1220).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let body: [UInt8] = [3, 3] + (0..<32).map { UInt8($0) } + [32] + (0..<32).map { UInt8($0) } + two(6) + [0x13, 1, 0x13, 2, 0x13, 3] + [1, 0] + two(exts.count) + exts
        let message: [UInt8] = [1, UInt8(body.count >> 16 & 255)] + two(body.count) + body
        return asOne(message)
    }
}
