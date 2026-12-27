import Foundation

/// How the app itself (not the site's window) reaches SoundCloud: covers, waveforms and the sound. Usually as any program;
/// through the go-between while `SiteAccess` has it on.
enum Net {
    private struct Now {
        var session = URLSession(configuration: .default)
        var sound = Net.quiet(nil)
        var door: StreamDoor?
        var helped = false
        var turn = 0
        var looking = false
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var now = Now()

    /// `port`: the go-between's; nil: as any program. Downloads that hang in the old way are asked anew in the new one (`data`).
    static func use(port: UInt16?) {
        let c = URLSessionConfiguration.default
        if let port { c.proxyConfigurations = [Fetch.proxy(port)] }
        let session = URLSession(configuration: c)
        let old = lock.withLock {
            let old = now.session
            now.session = session
            now.sound = quiet(port)
            // made once and kept: a track that plays through it goes on when the help is turned off
            if let port, now.door == nil { now.door = StreamDoor(through: port) }
            now.helped = port != nil
            now.turn += 1
            return old
        }
        old.getAllTasks { $0.forEach { $0.cancel() } }      // not invalidated: somebody may just be asking it for a download
    }

    /// `SiteAccess` is finding out how SoundCloud opens from here.
    static func looking(_ on: Bool) { lock.withLock { now.looking = on } }

    /// The address AVPlayer opens: a local one while the help is on, else the stream's own.
    static func stream(_ url: URL) -> URL { lock.withLock { now.helped ? now.door : nil }?.local(url) ?? url }

    /// For the pieces of a song (`OneFile`): no cookies, nothing kept.
    static func sound() -> URLSession { lock.withLock { now.sound } }
    private static func quiet(_ port: UInt16?) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        if let port { c.proxyConfigurations = [Fetch.proxy(port)] }
        c.timeoutIntervalForRequest = 15
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        return URLSession(configuration: c)
    }

    /// Downloads. One that failed while the way to SoundCloud was being found is tried once more in the new way.
    static func data(from url: URL) async throws -> (Data, URLResponse) {
        let (session, turn) = lock.withLock { (now.session, now.turn) }
        do { return try await session.data(from: url) } catch {
            for _ in 0..<80 {
                guard !Task.isCancelled else { throw error }
                guard lock.withLock({ now.looking && now.turn == turn }) else { break }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            let (next, nextTurn) = lock.withLock { (now.session, now.turn) }
            guard nextTurn != turn, !Task.isCancelled else { throw error }
            return try await next.data(from: url)
        }
    }
}
