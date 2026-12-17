import Darwin
import Foundation

/// A pretend Discord for the self-test: a local socket `discord-ipc-0` in a temporary folder of its own (never the real
/// Discord's folder). It answers the handshake with READY (or hangs up, `ready: false`) and records what arrives.
final class FakeDiscord: @unchecked Sendable {
    let dir: String
    private let listener: Int32
    private let ready: Bool
    private let lock = NSLock()
    private var stopped = false
    private var _clientIDs: [String] = []
    private var _activities: [[String: Any]?] = []     // one per SET_ACTIVITY; nil: the status was cleared
    private var _connections = 0

    var clientIDs: [String] { lock.withLock { _clientIDs } }
    var activities: [[String: Any]?] { lock.withLock { _activities } }
    var connections: Int { lock.withLock { _connections } }

    init?(ready: Bool = true) {
        self.ready = ready
        dir = NSTemporaryDirectory() + "sqd-" + UUID().uuidString.prefix(8)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0, var addr = Self.address(dir + "/discord-ipc-0") else { return nil }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0, listen(s, 4) == 0 else { close(s); return nil }
        listener = s
        Thread.detachNewThread { [self] in serve() }
    }

    func stop() {
        lock.withLock { stopped = true }
        Thread.sleep(forTimeInterval: 0.25)
        close(listener)
        try? FileManager.default.removeItem(atPath: dir)
    }

    private var isStopped: Bool { lock.withLock { stopped } }

    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in for (j, b) in bytes.enumerated() { raw[j] = UInt8(bitPattern: b) } }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    private func serve() {
        while !isStopped {
            var p = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 100) > 0 else { continue }
            let c = accept(listener, nil, nil)
            guard c >= 0 else { continue }
            var one: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            lock.withLock { _connections += 1 }
            talk(c)
            close(c)
        }
    }

    private func talk(_ c: Int32) {
        guard let hello = readFrame(c) else { return }
        lock.withLock { _clientIDs.append(hello["client_id"] as? String ?? "") }
        guard ready, writeFrame(c, op: 1, ["cmd": "DISPATCH", "evt": "READY"]) else { return }
        while let f = readFrame(c) {
            guard (f["cmd"] as? String) == "SET_ACTIVITY" else { continue }
            let a = (f["args"] as? [String: Any])?["activity"] as? [String: Any]
            lock.withLock { _activities.append(a) }
            _ = writeFrame(c, op: 1, ["cmd": "SET_ACTIVITY", "nonce": f["nonce"] ?? ""])
        }
    }

    /// Reads exactly `count` bytes, giving up when the other side hangs up or the fake is stopped.
    private func readExact(_ c: Int32, _ count: Int) -> [UInt8]? {
        var out: [UInt8] = []
        var buf = [UInt8](repeating: 0, count: max(count, 1))
        while out.count < count {
            if isStopped { return nil }
            var p = pollfd(fd: c, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 100) >= 0 else { return nil }
            if p.revents == 0 { continue }
            let n = read(c, &buf, count - out.count)
            if n <= 0 { return nil }
            out += buf[0..<n]
        }
        return out
    }

    private func readFrame(_ c: Int32) -> [String: Any]? {
        guard let head = readExact(c, 8) else { return nil }
        let len = Int(UInt32(head[4]) | UInt32(head[5]) << 8 | UInt32(head[6]) << 16 | UInt32(head[7]) << 24)
        guard len < 1_000_000, let body = readExact(c, len) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(body))) as? [String: Any]
    }

    private func writeFrame(_ c: Int32, op: UInt32, _ json: [String: Any]) -> Bool {
        guard let body = try? JSONSerialization.data(withJSONObject: json) else { return false }
        var data = Data()
        withUnsafeBytes(of: op.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(body.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(body)
        return data.withUnsafeBytes { write(c, $0.baseAddress!, data.count) == data.count }
    }
}
