import Foundation

/// How the first message of a connection leaves the computer. That message (TLS ClientHello) carries the site's name in the
/// open, and providers read it there. It is cut so that no single packet and no single TLS record holds the name; the site
/// puts it together as usual. The same ways, in the same order, as in SoundQuar for Windows (site-access/src/split.rs).
enum Way: String, CaseIterable, Sendable {
    /// as it is
    case none
    /// in several packets
    case packets
    /// the name in two TLS records
    case records
    /// two records in separate packets: the way that opened everything in the first report from a closed network
    case both
    /// two records, and the first one arrives after the second
    case late

    /// The order they are tried in.
    static let tried: [Way] = [.both, .late, .packets, .records]
}

enum FirstMessage {
    /// Sends it in the chosen way.
    static func send(_ hello: [UInt8], way: Way, to line: Line) -> Bool {
        let parts = pieces(hello, way)
        // "late": the first piece dies one hop away, the system repeats it by itself, so it arrives after the second one.
        var hops: Int32?
        if way == .late, parts.count > 1 {
            guard let h = line.hops, line.setHops(1) else { return false }
            hops = h
        }
        for (i, p) in parts.enumerated() {
            if i > 0 {
                usleep(30_000)
                if let h = hops { line.setHops(h); hops = nil }
            }
            guard line.write(p) else { return false }
        }
        return true
    }

    /// Where the site's name lies in a ClientHello record.
    static func name(in hello: [UInt8]) -> Range<Int>? {
        func u8(_ i: Int) -> Int? { hello.indices.contains(i) ? Int(hello[i]) : nil }
        func u16(_ i: Int) -> Int? { u8(i).flatMap { a in u8(i + 1).map { a << 8 | $0 } } }
        guard u8(0) == 22, u8(5) == 1 else { return nil }
        var i = 5 + 4 + 2 + 32
        guard let session = u8(i) else { return nil }
        i += 1 + session
        guard let ciphers = u16(i) else { return nil }
        i += 2 + ciphers
        guard let compression = u8(i) else { return nil }
        i += 1 + compression
        guard let all = u16(i) else { return nil }
        let end = i + 2 + all
        i += 2
        while i + 4 <= end {
            guard let kind = u16(i), let len = u16(i + 2) else { return nil }
            if kind == 0 {
                guard let n = u16(i + 7), i + 9 + n <= hello.count else { return nil }
                return i + 9..<i + 9 + n
            }
            i += 4 + len
        }
        return nil
    }

    /// The place to cut: the middle of "soundcloud.com", whatever stands before it.
    static func cut(_ hello: [UInt8]) -> Int {
        guard let at = name(in: hello) else { return hello.count / 2 }
        let dots = at.filter { hello[$0] == UInt8(ascii: ".") }
        let main = dots.count > 1 ? dots[dots.count - 2] + 1 : at.lowerBound
        return main + (at.upperBound - main) / 2
    }

    /// What to send, piece by piece.
    static func pieces(_ hello: [UInt8], _ way: Way) -> [[UInt8]] {
        let oneRecord = hello.count > 6 && hello[0] == 22 && 5 + (Int(hello[3]) << 8 | Int(hello[4])) == hello.count
        guard way != .none, oneRecord else { return [hello] }
        let at = cut(hello)
        guard at > 5, at < hello.count else { return [hello] }
        /// the same handshake message in two TLS records; the second one starts at `at` too
        func record(_ part: ArraySlice<UInt8>) -> [UInt8] { hello[..<3] + [UInt8(part.count >> 8), UInt8(part.count & 255)] + part }
        let a = record(hello[5..<at]), b = record(hello[at...])
        switch way {
        case .none: return [hello]
        case .packets: return [Array(hello[..<1]), Array(hello[1..<at]), Array(hello[at...])]
        case .records: return [a + b]
        case .both: return [Array(a[..<1]), Array(a[1...]), b]
        case .late: return [a, b]
        }
    }
}
