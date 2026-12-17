import Foundation
import Darwin

/// Discord Rich Presence over the local IPC socket ($TMPDIR/discord-ipc-N).
/// Talks only to the Discord app on this Mac; nothing is sent anywhere else.
/// All state is touched on `queue` only.
final class DiscordPresence: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cumulus.discord")
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var enabled = false
    private var clientID = ""
    private var track: TrackState?
    private var pending: DispatchWorkItem?
    private var lastSentKey = ""
    private var lastSentStart: Double = 0
    /// Where Discord's sockets are looked for (the self-test hands in its own folder with a pretend Discord).
    private let socketDir: String?

    init(socketDir: String? = nil) { self.socketDir = socketDir }

    // MARK: Public (thread-safe)

    func configure(enabled: Bool, clientID: String) {
        queue.async {
            let changed = self.clientID != clientID || self.enabled != enabled
            self.enabled = enabled
            self.clientID = clientID
            guard changed else { return }
            self.clearActivity()
            self.disconnect()
            self.schedule(after: 0.1)
        }
    }

    func update(_ state: TrackState) {
        queue.async {
            self.track = state
            // The player reports the position twice a second. A send already waiting is kept, not pushed back: pushing it
            // back on every report meant it never ran while a track played (0.8.1). A waiting retry (Discord not there)
            // keeps its 6 s, so reports do not turn into tries.
            if self.pending == nil { self.schedule(after: 1.0) }
        }
    }

    func shutdown() {
        queue.sync {
            self.pending?.cancel()
            self.pending = nil
            self.clearActivity()
            self.disconnect()
        }
    }

    // MARK: Scheduling

    private func schedule(after delay: Double) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.push() }
        pending = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func push() {
        pending = nil
        guard Self.wantsActivity(enabled: enabled, clientID: clientID, track: track), let s = track else { clearActivity(); return }

        let key = "\(s.title)|\(s.artist)|\(s.trackURL?.absoluteString ?? "")"
        let start = Date().timeIntervalSince1970 - s.position
        if key == lastSentKey, abs(start - lastSentStart) < 4, fd >= 0 { return }

        guard ensureConnected() else { schedule(after: 6); return } // Discord not running: retry later

        if sendActivity(Self.activity(for: s, start: start)) {
            lastSentKey = key
            lastSentStart = start
        } else {
            lastSentKey = ""
            schedule(after: 6)
        }
    }

    /// Whether a status should be shown: switched on, a valid Application ID, and a track that plays (paused: none).
    static func wantsActivity(enabled: Bool, clientID: String, track: TrackState?) -> Bool {
        guard enabled, DiscordConfig.isValid(clientID), let s = track else { return false }
        return s.hasTrack && s.playing
    }

    /// The activity ("Listening to"): title, artist, a timer, the cover and a button with a link to the track.
    static func activity(for s: TrackState, start: Double) -> [String: Any] {
        var activity: [String: Any] = [
            "type": 2, // "Listening to"
            "details": fit(s.title),
            "timestamps": s.duration > 0
                ? ["start": Int(start), "end": Int(start + s.duration)]
                : ["start": Int(start)],
        ]
        if !s.artist.isEmpty { activity["state"] = fit(s.artist) }
        // No "large_text": Discord shows it as a third (album) line, and it only repeated the title.
        if let art = s.artworkURL { activity["assets"] = ["large_image": art.absoluteString] }
        if let url = s.trackURL {
            activity["buttons"] = [["label": "Listen on SoundCloud", "url": url.absoluteString]]
        }
        return activity
    }

    private func clearActivity() {
        guard !lastSentKey.isEmpty else { return }
        lastSentKey = ""
        if fd >= 0 { _ = sendActivity(nil) }
    }

    // Discord wants 2...128 characters.
    private static func fit(_ s: String) -> String {
        var t = String(s.prefix(128))
        if t.count < 2 { t += " " }
        return t
    }

    // MARK: Protocol

    private func sendActivity(_ activity: [String: Any]?) -> Bool {
        var args: [String: Any] = ["pid": Int(ProcessInfo.processInfo.processIdentifier)]
        if let activity { args["activity"] = activity }
        let payload: [String: Any] = [
            "cmd": "SET_ACTIVITY", "args": args, "nonce": UUID().uuidString,
        ]
        guard writeFrame(op: 1, json: payload) else { disconnect(); return false }
        return true
    }

    private func ensureConnected() -> Bool {
        if fd >= 0 { return true }
        let base = socketDir ?? ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        let dir = base.hasSuffix("/") ? base : base + "/"
        for i in 0..<10 {
            if let s = openSocket(path: dir + "discord-ipc-\(i)") {
                fd = s
                let src = DispatchSource.makeReadSource(fileDescriptor: s, queue: queue)
                src.setEventHandler { [weak self] in
                    var buf = [UInt8](repeating: 0, count: 4096)
                    if read(s, &buf, buf.count) <= 0 { self?.disconnect() }
                }
                src.setCancelHandler { close(s) }
                readSource = src
                src.resume()
                return true
            }
        }
        return false
    }

    private func disconnect() {
        readSource?.cancel()   // the cancel handler closes the descriptor
        readSource = nil
        fd = -1
        lastSentKey = ""
    }

    /// Connects and performs the handshake. Returns a ready descriptor or nil.
    private func openSocket(path: String) -> Int32? {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return nil }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString) // includes the trailing NUL
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { close(s); return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (j, b) in bytes.enumerated() { raw[j] = UInt8(bitPattern: b) }
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { close(s); return nil }

        guard Self.writeFrame(fd: s, op: 0, json: ["v": 1, "client_id": clientID]),
              let reply = Self.readFrame(fd: s),
              (reply["evt"] as? String) == "READY" else { close(s); return nil }

        // Back to blocking reads without a timeout for the dispatch source.
        var none = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))
        return s
    }

    // MARK: Framing: [opcode u32 LE][length u32 LE][JSON]

    private func writeFrame(op: UInt32, json: [String: Any]) -> Bool {
        Self.writeFrame(fd: fd, op: op, json: json)
    }

    private static func writeFrame(fd: Int32, op: UInt32, json: [String: Any]) -> Bool {
        guard let body = try? JSONSerialization.data(withJSONObject: json) else { return false }
        var data = Data()
        withUnsafeBytes(of: op.littleEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(body.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(body)
        var sent = 0
        return data.withUnsafeBytes { (p: UnsafeRawBufferPointer) -> Bool in
            while sent < data.count {
                let n = write(fd, p.baseAddress! + sent, data.count - sent)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    private static func readExact(fd: Int32, count: Int) -> Data? {
        var out = Data()
        var buf = [UInt8](repeating: 0, count: count)
        while out.count < count {
            let n = read(fd, &buf, count - out.count)
            if n <= 0 { return nil }
            out.append(contentsOf: buf[0..<n])
        }
        return out
    }

    private static func readFrame(fd: Int32) -> [String: Any]? {
        guard let head = readExact(fd: fd, count: 8) else { return nil }
        let len = head.subdata(in: 4..<8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
        guard len < 1_000_000, let body = readExact(fd: fd, count: Int(len)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
    }
}
