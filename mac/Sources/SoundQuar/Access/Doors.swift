import Foundation
import Network

/// The ways out of this computer; the tests put a pretend closed network behind them.
struct Doors: Sendable {
    var dial: @Sendable (IPAddress, UInt16, TimeInterval) -> Line?
    /// the system's own DNS
    var lookup: @Sendable (String) -> [IPAddress]
    /// protected DNS; empty when none of its servers answers
    var secure: @Sendable (String) -> [IPAddress]

    static func real() -> Doors {
        let dial: @Sendable (IPAddress, UInt16, TimeInterval) -> Line? = { Wire.dial($0, port: $1, timeout: $2) }
        let dns = ProtectedDNS(dial: dial)
        return Doors(dial: dial, lookup: { Wire.lookup($0) }, secure: { dns.ask($0) })
    }

    static let connect: TimeInterval = 4
    static let silence: TimeInterval = 5

    /// The addresses that get protected DNS and a cut first message. Everything else (signing in through Google) passes as it is.
    static func isOurs(_ host: String) -> Bool {
        let h = host.lowercased()
        return ["soundcloud.com", "sndcdn.com", "soundcloud.cloud"].contains { h == $0 || h.hasSuffix("." + $0) }
    }
}

/// Names to addresses by a protected DNS (DNS over HTTPS, RFC 8484). Used only for SoundCloud's names.
final class ProtectedDNS: @unchecked Sendable {
    struct Server: Sendable { let name: String, ip: IPAddress, host: String }
    static let servers = [
        Server(name: "Cloudflare", ip: IPAddress(1, 1, 1, 1), host: "1.1.1.1"),
        Server(name: "Google", ip: IPAddress(8, 8, 8, 8), host: "8.8.8.8"),
        Server(name: "AdGuard", ip: IPAddress(94, 140, 14, 14), host: "dns.adguard-dns.com"),
    ]

    private let dial: @Sendable (IPAddress, UInt16, TimeInterval) -> Line?
    private let lock = NSLock()
    private var door: GoBetween?, session: URLSession?

    init(dial: @escaping @Sendable (IPAddress, UInt16, TimeInterval) -> Line?) { self.dial = dial }
    deinit { session?.invalidateAndCancel() }

    /// Its own go-between, opened by the first question (an open network never asks one): the servers' addresses are known, and
    /// their names are cut as well.
    private func opened() -> URLSession? {
        lock.withLock {
            if session == nil {
                door = GoBetween(Doors(dial: dial, lookup: { _ in [] }, secure: { _ in [] }), way: .both, tries: 1, only: { host in
                    ProtectedDNS.servers.filter { $0.host == host }.map(\.ip)
                })
                session = door.map { Fetch.session(through: $0.port, timeout: 6) }
            }
            return session
        }
    }

    /// The three servers one after another, a quarter of a second apart; the first good answer wins.
    func ask(_ host: String) -> [IPAddress] {
        guard let session = opened() else { return [] }
        return race(Self.servers.map { s in { @Sendable in Self.ask(s, host, session) } }) ?? []
    }

    private static func ask(_ server: Server, _ host: String, _ session: URLSession) -> [IPAddress]? {
        guard let url = URL(string: "https://\(server.host)/dns-query") else { return nil }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.httpBody = Data(question(host))
        r.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
        r.setValue("application/dns-message", forHTTPHeaderField: "Accept")
        guard case .success(let a) = Fetch.wait(session, r, max: 65_536), a.code == 200 else { return nil }
        let found = (answers(a.body) ?? []).filter { !$0.isStub }
        return found.isEmpty ? nil : found
    }

    /// A question for the IPv4 addresses of `host`.
    static func question(_ host: String) -> [UInt8] {
        var q: [UInt8] = [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        for label in host.split(separator: ".") { q.append(UInt8(min(63, label.utf8.count))); q += label.utf8.prefix(63) }
        return q + [0, 0, 1, 0, 1]
    }

    /// The A records of an answer; nil when the message is broken or says "error".
    static func answers(_ m: [UInt8]) -> [IPAddress]? {
        func u16(_ i: Int) -> Int? { i + 1 < m.count ? Int(m[i]) << 8 | Int(m[i + 1]) : nil }
        func skipName(_ from: Int) -> Int? {
            var i = from
            while i < m.count {
                let n = Int(m[i])
                if n == 0 { return i + 1 }
                if n & 0xC0 == 0xC0 { return i + 2 }
                i += n + 1
            }
            return nil
        }
        guard m.count > 3, m[3] & 0x0F == 0, let questions = u16(4), let records = u16(6) else { return nil }
        var i = 12
        for _ in 0..<questions { guard let n = skipName(i) else { return nil }; i = n + 4 }
        var out: [IPAddress] = []
        for _ in 0..<records {
            guard let n = skipName(i), let kind = u16(n), let len = u16(n + 8), n + 10 + len <= m.count else { return nil }
            if kind == 1, len == 4, let ip = IPAddress(bytes: Array(m[n + 10..<n + 14])) { out.append(ip) }
            i = n + 10 + len
        }
        return out
    }
}

/// Why a try did not reach the site: one word for the log.
enum AccessFail: Error, Equatable, CustomStringConvertible {
    case noAddress, stub, silence, broken, certificate, country, odd(Int)
    var description: String {
        switch self {
        case .noAddress: return "no address"
        case .stub: return "stub address"
        case .silence: return "silence"
        case .broken: return "broken off"
        case .certificate: return "certificate"
        case .country: return "refused by the site for this country"
        case .odd(let c): return "error \(c)"
        }
    }
    init(_ e: Error) {
        let e = e as NSError
        switch e.domain == NSURLErrorDomain ? e.code : 0 {
        case NSURLErrorTimedOut: self = .silence
        case NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost, NSURLErrorSecureConnectionFailed: self = .broken
        case NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid: self = .certificate
        default: self = .odd(e.code)
        }
    }
}

/// One short HTTPS exchange of our own, waited for: a question to a protected DNS, or a look whether the site opens.
final class Fetch: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Answer { let code: Int, body: [UInt8] }

    static func proxy(_ port: UInt16) -> ProxyConfiguration {
        ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
    }
    /// A session of its own that goes through the go-between at `port`, keeps nothing and sends no cookies.
    static func session(through port: UInt16, timeout: TimeInterval) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.proxyConfigurations = [proxy(port)]
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = 20
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        return URLSession(configuration: c)
    }

    /// Blocks until the answer is there or `max` bytes of it have come (never call it on the main thread or in a Swift task).
    static func wait(_ session: URLSession, _ request: URLRequest, max: Int) -> Result<Answer, AccessFail> {
        let f = Fetch(max: max)
        let task = session.dataTask(with: request)
        task.delegate = f
        task.resume()
        f.done.wait()
        return f.result
    }

    private let max: Int
    private let done = DispatchSemaphore(value: 0)
    private var code = 0
    private var body: [UInt8] = []
    private var enough = false
    private var result: Result<Answer, AccessFail> = .failure(.broken)
    private init(max: Int) { self.max = max }

    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }      // that is an answer too
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        code = (r as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(.allow)
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        body += data
        if body.count >= max, !enough { enough = true; dataTask.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error, !enough { result = .failure(AccessFail(error)) } else {
            let refused = code == 451 || (code == 403 && String(decoding: body, as: UTF8.self).contains("block access from your country"))
            result = refused ? .failure(.country) : .success(Answer(code: code, body: body))
        }
        done.signal()
    }
}
