import Darwin
import Foundation

/// The sound: AVPlayer has no setting for a go-between, so it gets an address on this computer, and the app itself brings
/// the stream there through the go-between (127.0.0.1 only; the address has a random key, new at every start, so that other
/// programs cannot use it). Playlists are read and their addresses changed to local ones; everything else passes as it is.
/// Only SoundCloud's own https addresses are brought.
final class StreamDoor: @unchecked Sendable {
    private let key: String
    private let door: LocalDoor
    private let session: URLSession
    var port: UInt16 { door.port }
    var connections: Int { door.connections }

    /// `helps`: which hosts are brought.
    convenience init?(through port: UInt16, helps: @escaping @Sendable (String) -> Bool = Doors.isOurs) {
        let c = URLSessionConfiguration.ephemeral
        c.proxyConfigurations = [Fetch.proxy(port)]
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 6 * 3600
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        self.init(session: URLSession(configuration: c), helps: helps)
    }
    init?(session: URLSession, helps: @escaping @Sendable (String) -> Bool) {
        let key = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        guard let door = LocalDoor("stream-door", serve: { StreamDoor.serve($0, key: key, session: session, helps: helps) }) else { return nil }
        (self.key, self.door, self.session) = (key, door, session)
        self.helps = helps
        self.home = "http://127.0.0.1:\(door.port)/\(key)/"
    }
    deinit { session.invalidateAndCancel() }
    private let helps: @Sendable (String) -> Bool
    private let home: String

    /// The local address of a stream; an address that is not SoundCloud's stays as it is.
    func local(_ url: URL) -> URL { Self.local(url, home: home, helps: helps) }

    private static func local(_ url: URL, home: String, helps: (String) -> Bool) -> URL {
        guard url.scheme == "https", let host = url.host, helps(host), url.port == nil || url.port == 443 else { return url }
        let code = Data(url.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        // the file's name stays at the end: AVPlayer looks at it
        let name = url.lastPathComponent.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
        return URL(string: home + code + "/" + (name.isEmpty ? "stream" : String(name.suffix(80)))) ?? url
    }

    /// The real address behind a local path; nil: another key, or not an address we bring.
    static func real(path: String, key: String, helps: (String) -> Bool) -> URL? {
        let p = path.split(separator: "/", omittingEmptySubsequences: false)
        guard p.count == 4, p[0].isEmpty, p[1] == key else { return nil }
        var code = p[2].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while code.count % 4 != 0 { code += "=" }
        guard let d = Data(base64Encoded: code), let u = URL(string: String(decoding: d, as: UTF8.self)),
              u.scheme == "https", let host = u.host, helps(host), u.port == nil || u.port == 443 else { return nil }
        return u
    }

    /// A playlist with every address of SoundCloud made local; `base` is where the playlist came from.
    static func rewrite(_ text: String, base: URL, home: String, helps: (String) -> Bool) -> String {
        func changed(_ s: String) -> String {
            guard let u = URL(string: s, relativeTo: base)?.absoluteURL, u.scheme == "https" else { return s }
            return local(u, home: home, helps: helps).absoluteString
        }
        // "\r\n" is one character for Swift, so it is made "\n" first
        return text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { raw -> String in
            let line = String(raw)
            if line.isEmpty { return line }
            if !line.hasPrefix("#") { return changed(line) }
            guard let a = line.range(of: "URI=\""), let end = line[a.upperBound...].firstIndex(of: "\"") else { return line }
            return line.replacingCharacters(in: a.upperBound..<end, with: changed(String(line[a.upperBound..<end])))
        }.joined(separator: "\n")
    }

    /// What of AVPlayer's own question goes on to SoundCloud.
    private static let passedOn = ["range", "if-range", "user-agent", "accept", "accept-language", "x-playback-session-id"]

    private static func serve(_ near: Line, key: String, session: URLSession, helps: @escaping @Sendable (String) -> Bool) {
        near.readTimeout(15)
        guard let head = near.readHead(max: 16_384) else { return }
        let lines = head.components(separatedBy: "\r\n")
        let words = lines[0].split(separator: " ")
        func refuse(_ status: String) { near.write("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") }
        guard words.count == 3, words[0] == "GET" || words[0] == "HEAD" else { refuse("405 Method Not Allowed"); return }
        guard let url = real(path: String(words[1]), key: key, helps: helps) else { refuse("404 Not Found"); return }
        var r = URLRequest(url: url)
        r.httpMethod = String(words[0])
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased()
            if passedOn.contains(name) { r.setValue(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces), forHTTPHeaderField: name) }
        }
        r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let flow = Flow()
        let task = session.dataTask(with: r)
        task.delegate = flow
        flow.task = task
        task.resume()
        defer { task.cancel() }
        guard let answer = flow.head() else { refuse("502 Bad Gateway"); return }
        let type = answer.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
        let from = answer.url ?? url
        if answer.statusCode == 200, r.httpMethod == "GET", type.lowercased().contains("mpegurl") || from.pathExtension.lowercased() == "m3u8" {
            var body = Data()
            while let d = flow.next() { body += d; if body.count > 8_000_000 { refuse("502 Bad Gateway"); return } }
            guard flow.whole else { refuse("502 Bad Gateway"); return }
            let home = "http://127.0.0.1:\(portOf(near))/\(key)/"
            let text = Array(rewrite(String(decoding: body, as: UTF8.self), base: from, home: home, helps: helps).utf8)
            near.write("HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(text.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n")
            near.write(text)
            return
        }
        var out = "HTTP/1.1 \(answer.statusCode) \(answer.statusCode < 300 ? "OK" : "No")\r\nContent-Type: \(type)\r\nConnection: close\r\n"
        if answer.expectedContentLength >= 0 { out += "Content-Length: \(answer.expectedContentLength)\r\n" }
        for name in ["Content-Range", "Accept-Ranges", "ETag", "Last-Modified"] { if let v = answer.value(forHTTPHeaderField: name) { out += "\(name): \(v)\r\n" } }
        guard near.write(out + "\r\n") else { return }
        while let d = flow.next() { guard d.withUnsafeBytes({ near.write($0) }) else { return } }
    }

    private static func portOf(_ line: Line) -> UInt16 {
        var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(line.fd, $0, &n) } }
        return UInt16(bigEndian: a.sin_port)
    }

    /// One answer on its way: what has come waits here until AVPlayer takes it. When more than a megabyte waits, the download
    /// pauses (AVPlayer reads a long track slowly, and it must not all be loaded into memory).
    private final class Flow: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        static let most = 1 << 20
        weak var task: URLSessionDataTask?
        private let c = NSCondition()
        private var answer: HTTPURLResponse?
        private var parts: [Data] = []
        private var waiting = 0
        private var paused = false
        private var over = false
        private(set) var whole = false

        /// Waits for the beginning of the answer.
        func head() -> HTTPURLResponse? {
            c.lock(); defer { c.unlock() }
            while answer == nil, !over { c.wait() }
            return answer
        }
        /// Waits for the next piece; nil: that was all.
        func next() -> Data? {
            c.lock(); defer { c.unlock() }
            while parts.isEmpty, !over { c.wait() }
            guard !parts.isEmpty else { return nil }
            let d = parts.removeFirst()
            waiting -= d.count
            if paused, waiting < Self.most / 4 { paused = false; task?.resume() }
            return d
        }

        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(newRequest.url?.scheme == "https" ? newRequest : nil)
        }
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            c.lock(); answer = r as? HTTPURLResponse; c.broadcast(); c.unlock()
            completionHandler(.allow)
        }
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            c.lock()
            parts.append(data)
            waiting += data.count
            if waiting > Self.most, !paused { paused = true; dataTask.suspend() }
            c.broadcast()
            c.unlock()
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            c.lock(); over = true; whole = error == nil; c.broadcast(); c.unlock()
        }
    }
}
