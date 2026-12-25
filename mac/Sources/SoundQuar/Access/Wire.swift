import Darwin
import Foundation

/// An IP address as bytes: 4 of them (IPv4) or 16 (IPv6).
struct IPAddress: Hashable, CustomStringConvertible, Sendable {
    let bytes: [UInt8]

    init(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) { bytes = [a, b, c, d] }
    init?(bytes: [UInt8]) {
        guard bytes.count == 4 || bytes.count == 16 else { return nil }
        self.bytes = bytes
    }
    init?(_ text: String) {
        var v4 = [UInt8](repeating: 0, count: 4), v6 = [UInt8](repeating: 0, count: 16)
        if inet_pton(AF_INET, text, &v4) == 1 { bytes = v4 } else if inet_pton(AF_INET6, text, &v6) == 1 { bytes = v6 } else { return nil }
    }

    var description: String {
        var out = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        return inet_ntop(bytes.count == 4 ? AF_INET : AF_INET6, bytes, &out, socklen_t(out.count)) == nil ? "?" : String(cString: out)
    }

    /// An IPv4 address, also when it is written inside an IPv6 one (::ffff:1.2.3.4).
    private var v4: [UInt8]? {
        if bytes.count == 4 { return bytes }
        return bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 255 && bytes[11] == 255 ? Array(bytes[12...]) : nil
    }
    /// This computer itself.
    var isOwn: Bool {
        if let v = v4 { return v[0] == 127 || v == [0, 0, 0, 0] }
        return bytes.dropLast().allSatisfy { $0 == 0 } && bytes[15] <= 1
    }
    /// Addresses that no public site has: a stub in place of a real answer.
    var isStub: Bool {
        if isOwn { return true }
        guard let v = v4 else { return false }
        return v[0] == 10 || (v[0] == 172 && v[1] & 0xF0 == 16) || (v[0] == 192 && v[1] == 168) || (v[0] == 169 && v[1] == 254) || (v[0] == 100 && v[1] & 0xC0 == 64)
    }
}

/// One TCP connection, with plain blocking reads and writes: what leaves in one `write` leaves in one packet, which
/// `FirstMessage` needs. Closed when nobody holds it any more.
final class Line: @unchecked Sendable {
    enum Got: Equatable { case bytes([UInt8]), end, silence, broken }

    let fd: Int32
    init(fd: Int32) {
        self.fd = fd
        set(SOL_SOCKET, SO_NOSIGPIPE, 1)
        set(IPPROTO_TCP, TCP_NODELAY, 1)
    }
    deinit { close(fd) }

    @discardableResult private func set(_ level: Int32, _ name: Int32, _ value: Int32) -> Bool {
        var v = value
        return setsockopt(fd, level, name, &v, socklen_t(MemoryLayout<Int32>.size)) == 0
    }

    func read(_ max: Int) -> Got {
        var b = [UInt8](repeating: 0, count: max)
        while true {
            let n = Darwin.read(fd, &b, max)
            if n > 0 { b.removeLast(max - n); return .bytes(b) }
            if n == 0 { return .end }
            if errno == EINTR { continue }
            return errno == EAGAIN || errno == EWOULDBLOCK ? .silence : .broken
        }
    }
    func readExact(_ count: Int) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity(count)
        while out.count < count {
            guard case .bytes(let b) = read(count - out.count) else { return nil }
            out += b
        }
        return out
    }
    /// A request's head up to the empty line; nil: the other side left, was silent, or never ends its head.
    func readHead(max: Int) -> String? {
        var head: [UInt8] = []
        while !head.suffix(4).elementsEqual([13, 10, 13, 10]) {
            guard head.count < max, case .bytes(let b) = read(1) else { return nil }
            head += b
        }
        return String(decoding: head, as: UTF8.self)
    }

    @discardableResult func write(_ data: [UInt8]) -> Bool { data.withUnsafeBytes { write($0) } }
    @discardableResult func write(_ text: String) -> Bool { write(Array(text.utf8)) }
    @discardableResult func write(_ data: UnsafeRawBufferPointer) -> Bool {
        var at = 0
        while at < data.count {
            let n = Darwin.write(fd, data.baseAddress! + at, data.count - at)
            if n > 0 { at += n } else if n < 0, errno == EINTR { continue } else { return false }
        }
        return true
    }

    /// 0: wait for ever.
    func readTimeout(_ seconds: TimeInterval) {
        var t = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - seconds.rounded(.down)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
    }
    /// How many hops a packet lives (nil: could not be read).
    var hops: Int32? {
        get {
            var v: Int32 = 0, n = socklen_t(MemoryLayout<Int32>.size)
            let (level, name) = hopsOption
            return getsockopt(fd, level, name, &v, &n) == 0 ? v : nil
        }
    }
    @discardableResult func setHops(_ n: Int32) -> Bool { let (level, name) = hopsOption; return set(level, name, n) }
    private var hopsOption: (Int32, Int32) {
        var a = sockaddr_storage(), n = socklen_t(MemoryLayout<sockaddr_storage>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &n) } }
        return a.ss_family == sa_family_t(AF_INET6) ? (IPPROTO_IPV6, IPV6_UNICAST_HOPS) : (IPPROTO_IP, IP_TTL)
    }

    func endWriting() { shutdown(fd, SHUT_WR) }
    func hangUp() { shutdown(fd, SHUT_RDWR) }

    /// Passes bytes on until one side ends.
    static func copy(from: Line, to: Line) {
        let size = 64 * 1024
        let b = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { b.deallocate() }
        while true {
            let n = Darwin.read(from.fd, b, size)
            if n < 0, errno == EINTR { continue }
            guard n > 0, to.write(UnsafeRawBufferPointer(start: b, count: n)) else { return }
        }
    }
}

enum Wire {
    /// Connects, waiting at most `timeout`.
    static func dial(_ ip: IPAddress, port: UInt16, timeout: TimeInterval) -> Line? {
        let v4 = ip.bytes.count == 4
        let fd = socket(v4 ? AF_INET : AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let line = Line(fd: fd)
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        let r = withAddress(ip, port) { connect(fd, $0, $1) }
        if r != 0 {
            guard errno == EINPROGRESS else { return nil }
            var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            guard poll(&p, 1, Int32(timeout * 1000)) == 1 else { return nil }
            var e: Int32 = 0, n = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &e, &n) == 0, e == 0 else { return nil }
        }
        _ = fcntl(fd, F_SETFL, flags)
        return line
    }

    static func withAddress<T>(_ ip: IPAddress, _ port: UInt16, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        if ip.bytes.count == 4 {
            var a = sockaddr_in()
            a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian
            withUnsafeMutableBytes(of: &a.sin_addr) { $0.copyBytes(from: ip.bytes) }
            return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
        var a = sockaddr_in6()
        a.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size); a.sin6_family = sa_family_t(AF_INET6); a.sin6_port = port.bigEndian
        withUnsafeMutableBytes(of: &a.sin6_addr) { $0.copyBytes(from: ip.bytes) }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
    }

    /// The addresses the system's own DNS gives.
    static func lookup(_ host: String) -> [IPAddress] {
        var hints = addrinfo(); hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var out: [IPAddress] = []
        var at = list
        while let a = at?.pointee {
            if a.ai_family == AF_INET {
                a.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in
                    if let ip = withUnsafeBytes(of: p.pointee.sin_addr, { IPAddress(bytes: Array($0)) }) { out.append(ip) }
                }
            } else if a.ai_family == AF_INET6 {
                a.ai_addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in
                    if let ip = withUnsafeBytes(of: p.pointee.sin6_addr, { IPAddress(bytes: Array($0)) }) { out.append(ip) }
                }
            }
            at = a.ai_next
        }
        return out
    }
}

/// A door on this computer only (127.0.0.1): nobody from the network can knock.
final class LocalDoor: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32
    private let lock = NSLock()
    private var shut = false
    private var open = 0
    /// More connections than this at once are turned away.
    static let most = 256

    /// Every caller gets a thread of its own.
    init?(_ name: String, serve: @escaping @Sendable (Line) -> Void) {
        LocalDoor.roomForConnections()
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let home = IPAddress(127, 0, 0, 1)
        guard Wire.withAddress(home, 0, { Darwin.bind(fd, $0, $1) }) == 0, listen(fd, 128) == 0 else { close(fd); return nil }
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &n) } }
        self.fd = fd
        port = UInt16(bigEndian: a.sin_port)
        inBackground(name) { [weak self] in
            defer { close(fd) }
            while true {
                let c = accept(fd, nil, nil)
                guard let self, !self.lock.withLock({ self.shut }) else { if c >= 0 { close(c) }; return }
                guard c >= 0 else { usleep(50_000); continue }        // out of sockets for a moment
                let line = Line(fd: c)
                guard self.lock.withLock({ if self.open >= Self.most { return false }; self.open += 1; return true }) else { continue }
                inBackground(name) { [weak self] in
                    serve(line)
                    if let self { self.lock.withLock { self.open -= 1 } }
                }
            }
        }
    }
    deinit { stop() }

    var connections: Int { lock.withLock { open } }

    /// No new callers; those inside finish by themselves.
    func stop() {
        guard lock.withLock({ if shut { return false }; shut = true; return true }) else { return }
        _ = Wire.dial(IPAddress(127, 0, 0, 1), port: port, timeout: 1)       // wakes the waiting thread, which then leaves
    }

    /// An app started from the Finder may hold only 256 open files and connections; each helped connection takes two.
    private static func roomForConnections() {
        var r = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &r) == 0, r.rlim_cur < 1024 else { return }
        r.rlim_cur = min(1024, r.rlim_max)
        setrlimit(RLIMIT_NOFILE, &r)
    }
}

/// Blocking work on a thread of its own (never on Swift's shared ones, which must not wait).
func inBackground(_ name: String, _ work: @escaping @Sendable () -> Void) {
    let t = Thread(block: work)
    t.name = name
    t.stackSize = 512 * 1024
    t.start()
}

private final class Board<T>: @unchecked Sendable { let c = NSCondition(); var winner: T?; var over = 0 }

/// Several tries at once, the first that succeeds wins. The next one starts after `gap`, or at once when one before it has failed.
func race<T>(_ jobs: [@Sendable () -> T?], gap: TimeInterval = 0.25) -> T? {
    let b = Board<T>()
    b.c.lock()
    defer { b.c.unlock() }
    for (i, job) in jobs.enumerated() {
        let before = b.over
        inBackground("race") {
            let r = job()
            b.c.lock()
            if b.winner == nil { b.winner = r }
            b.over += 1
            b.c.broadcast()
            b.c.unlock()
        }
        let until = i == jobs.count - 1 ? Date.distantFuture : Date(timeIntervalSinceNow: gap)
        while b.winner == nil, i == jobs.count - 1 ? b.over < jobs.count : b.over == before, b.c.wait(until: until) {}
        if let w = b.winner { return w }
    }
    return nil
}
