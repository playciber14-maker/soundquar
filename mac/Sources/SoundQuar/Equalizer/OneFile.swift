import Darwin
import Foundation

/// A stream as one file. AVPlayer lets nobody touch the sound of an HLS stream, but it does with a file. So the app brings the
/// pieces of the stream itself and hands them to AVPlayer from an address on this computer as one long m4a (`SongFile`), of
/// which only the parts that are asked for are loaded. Only used while the equalizer is on.
///
/// 127.0.0.1 only, and the address has a random key, new at every start, so that other programs cannot use it. Nothing is
/// written to the disk.
final class OneFile: @unchecked Sendable {
    static let shared = OneFile()

    enum Trouble: Error, Equatable {
        case unfit                          // no such file can be made of this stream
        case refused(Int)                   // the server's answer: 403 and 404 mean the address has expired
        case network
    }

    typealias Fetch = @Sendable (URL, @escaping @Sendable (Result<Data, Trouble>) -> Void) -> Void
    /// The app's way to the stream, through the go-between while it helps.
    static let net: Fetch = { url, done in
        var r = URLRequest(url: url)
        r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        Net.sound().dataTask(with: r) { d, a, e in
            guard e == nil, let d, let code = (a as? HTTPURLResponse)?.statusCode else { done(.failure(.network)); return }
            done(code == 200 ? .success(d) : .failure(.refused(code)))
        }.resume()
    }

    private let fetch: Fetch
    private let key = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    private let lock = NSLock()
    private var door: LocalDoor?
    private var songs: [String: Weak] = [:]
    private struct Weak { weak var song: Song? }

    init(fetch: @escaping Fetch = OneFile.net) { self.fetch = fetch }
    var connections: Int { lock.withLock { door }?.connections ?? 0 }

    /// Opens the stream at `playlist` as a file. The first piece is loaded here: it tells how long a frame is, and it is
    /// needed first anyway.
    func open(_ playlist: URL, from second: Double = 0) async throws -> Song {
        var address = playlist, list: SongFile.Playlist?
        for _ in 0..<2 where list == nil {
            switch SongFile.playlist(String(decoding: try await bytes(address), as: UTF8.self), base: address) {
            case .song(let p): list = p
            case .list(let u): address = u
            case .unfit: throw Trouble.unfit
            }
        }
        guard let list else { throw Trouble.unfit }
        var t = 0.0, found = 0
        for (i, s) in list.seconds.enumerated() where t <= second { found = i; t += s }
        let at = found
        async let a = bytes(list.start)
        async let b = bytes(list.pieces[at])
        guard let start = SongFile.start([UInt8](try await a)), let piece = SongFile.piece([UInt8](try await b)), let frame = piece.frame ?? start.frame, (256...4096).contains(frame) else { throw Trouble.unfit }
        let places = SongFile.places(list.seconds, rate: start.rate, frame: frame)
        // the playlist and the piece must agree on how much sound there is
        guard abs(places[at + 1] - places[at] - piece.frames.count) <= 2, let end = places.last, let head = SongFile.head(start, frame: frame, frames: end) else { throw Trouble.unfit }
        guard let door = theDoor() else { throw Trouble.network }
        let id = UUID().uuidString
        let song = Song(url: URL(string: "http://127.0.0.1:\(door.port)/\(key)/\(id)/sound.m4a")!, head: head, places: places, pieces: list.pieces, fetch: fetch, ready: (at, piece), second: Double(frame) / Double(start.rate))
        song.heard(second)
        lock.withLock { songs = songs.filter { $0.value.song != nil }; songs[id] = Weak(song: song) }
        return song
    }

    private func bytes(_ u: URL) async throws -> Data {
        try await withCheckedThrowingContinuation { c in fetch(u) { c.resume(with: $0) } }
    }

    private func theDoor() -> LocalDoor? {
        lock.withLock {
            if door == nil { door = LocalDoor("one-file") { [weak self] in self?.serve($0) } }
            return door
        }
    }

    private func serve(_ line: Line) {
        line.readTimeout(15)
        guard let head = line.readHead(max: 16_384) else { return }
        let lines = head.components(separatedBy: "\r\n"), words = lines[0].split(separator: " ")
        func refuse(_ status: String) { line.write("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n") }
        guard words.count == 3, words[0] == "GET" || words[0] == "HEAD" else { refuse("405 Method Not Allowed"); return }
        let p = words[1].split(separator: "/", omittingEmptySubsequences: false)
        guard p.count == 4, p[0].isEmpty, p[1] == key, let song = lock.withLock({ songs[String(p[2])]?.song }) else { refuse("404 Not Found"); return }
        var from = 0, to = song.size - 1, part = false
        if let r = lines.dropFirst().first(where: { $0.lowercased().hasPrefix("range:") })?.components(separatedBy: "bytes=").last {
            let ends = r.trimmingCharacters(in: .whitespaces).split(separator: "-", omittingEmptySubsequences: false)
            guard ends.count == 2, let a = Int(ends[0]) ?? (Int(ends[1]).map { max(0, song.size - $0) }), a < song.size else { refuse("416 Range Not Satisfiable"); return }
            from = a; part = true
            if !ends[0].isEmpty, let b = Int(ends[1]) { to = min(to, b) }
            guard from <= to else { refuse("416 Range Not Satisfiable"); return }
        }
        guard line.write("HTTP/1.1 \(part ? "206 Partial Content" : "200 OK")\r\nContent-Type: audio/mp4\r\nAccept-Ranges: bytes\r\nContent-Length: \(to - from + 1)\r\nCache-Control: no-store\r\nConnection: close\r\n"
                         + (part ? "Content-Range: bytes \(from)-\(to)/\(song.size)\r\n" : "") + "\r\n"), words[0] == "GET" else { return }
        song.write(from, to, line)
    }

    // MARK: One song

    final class Song: @unchecked Sendable {
        let url: URL
        let size: Int
        /// Seconds of one frame.
        private let second: Double
        private let head: [UInt8]
        private let places: [Int]
        private let pieces: [URL]
        private let fetch: Fetch
        private enum Slot { case loading, here(SongFile.Piece, used: Int), failed }
        private let c = NSCondition()
        private var slots: [Int: Slot] = [:]
        private var turn = 0
        private var playing = 0.0
        private var over = false
        private var trouble: Trouble?
        private var lost = Set<Int>(), given = Set<Int>()
        /// How many pieces were loaded (for the self-test).
        private(set) var loads = 0

        /// Pieces a player gets at once when it asks for a place; more only as far ahead of the sound as `ahead` seconds.
        static let atOnce = 6
        static let ahead = 90.0
        /// Pieces kept in memory (about 200 KB each).
        static let kept = 12
        /// Without a connection a piece is tried again after these seconds, then every two: when it is back, the song goes on.
        static let pauses: [Double] = [0.3, 0.8, 2]

        init(url: URL, head: [UInt8], places: [Int], pieces: [URL], fetch: @escaping Fetch, ready: (Int, SongFile.Piece), second: Double) {
            self.url = url; self.head = head; self.places = places; self.pieces = pieces; self.fetch = fetch; self.second = second
            size = head.count + places.last! * SongFile.room
            slots[ready.0] = .here(ready.1, used: 0)
        }

        /// The player is at this second.
        func heard(_ s: Double) { c.lock(); playing = s; c.broadcast(); c.unlock() }
        /// The player let the song go: everybody who waits for a piece leaves.
        func close() { c.lock(); over = true; slots = [:]; c.broadcast(); c.unlock() }
        /// The sound at this second cannot come: the address has expired (`refused`), or the piece cannot be read (`unfit`).
        /// AVPlayer would play silence there. After a refusal every piece it does not have yet is lost.
        func lost(at s: Double) -> Trouble? {
            c.lock(); defer { c.unlock() }
            guard trouble != nil, let end = places.dropFirst().firstIndex(where: { s < Double($0) * second }) else { return nil }
            return lost.contains(end - 1) || !given.contains(end - 1) ? trouble : nil
        }
        /// Some piece could not come (for whoever asks why the file did not open).
        var broken: Trouble? { c.lock(); defer { c.unlock() }; return trouble }

        private func load(_ i: Int, _ attempt: Int = 0) {
            fetch(pieces[i]) { [weak self] r in
                guard let self else { return }
                var got: SongFile.Piece?, why = Trouble.network
                switch r {
                case .success(let d): got = SongFile.piece([UInt8](d))
                case .failure(let t): why = t
                }
                if case .success = r, got == nil { why = .unfit }
                self.c.lock(); defer { self.c.unlock() }
                guard !self.over else { return }
                var final = false
                switch why {
                case .refused(let code): final = (400..<500).contains(code)
                case .unfit: final = attempt >= Self.pauses.count
                case .network: break
                }
                if let got {
                    self.slots[i] = .here(got, used: self.turn)
                    self.lost.remove(i)
                    if self.lost.isEmpty { self.trouble = nil }
                    self.tidy(but: i)
                } else if final {
                    self.slots[i] = .failed
                    self.lost.insert(i)
                    self.trouble = why
                } else {
                    DispatchQueue.global().asyncAfter(deadline: .now() + Self.pauses[min(attempt, Self.pauses.count - 1)]) { [weak self] in self?.load(i, attempt + 1) }
                    return
                }
                self.c.broadcast()
            }
        }
        private func want(_ i: Int) {                     // under the lock
            guard slots[i] == nil, pieces.indices.contains(i) else { return }
            slots[i] = .loading
            loads += 1
            load(i)
        }
        private func tidy(but keep: Int) {                // under the lock
            let here = slots.compactMap { k, v -> (Int, Int)? in if case .here(_, let u) = v { return (k, u) }; return nil }
            guard here.count > Self.kept else { return }
            for (k, _) in here.filter({ $0.0 != keep }).sorted(by: { $0.1 < $1.1 }).prefix(here.count - Self.kept) { slots[k] = nil }
        }

        /// Waits for piece `i`; the one after it is ordered at the same time.
        private func piece(_ i: Int) -> SongFile.Piece? {
            c.lock(); defer { c.unlock() }
            turn += 1
            while !over {
                want(i); want(i + 1)
                switch slots[i] {
                case .here(let p, _): slots[i] = .here(p, used: turn); given.insert(i); return p
                case .failed: slots[i] = nil; return nil    // whoever asks next tries again
                default: c.wait()
                }
            }
            return nil
        }

        /// The player reads on far ahead of the sound: it waits, unless it has left.
        private func patience(_ i: Int, _ line: Line) -> Bool {
            c.lock(); defer { c.unlock() }
            while !over, Double(places[i]) * second > playing + Self.ahead {
                c.wait(until: Date(timeIntervalSinceNow: 1))
                var b: UInt8 = 0
                let n = recv(line.fd, &b, 1, MSG_PEEK | MSG_DONTWAIT)
                if n == 0 || (n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) { return false }
            }
            return !over
        }

        fileprivate func write(_ from: Int, _ to: Int, _ line: Line) {
            var at = from
            if at < head.count {
                let end = min(to + 1, head.count)
                guard line.write(Array(head[at..<end])) else { return }
                at = end
            }
            let room = SongFile.room
            var i = -1, given = 0
            while at <= to {
                let frame = (at - head.count) / room
                if i < 0 || frame >= places[i + 1] { i = places.dropFirst().firstIndex { frame < $0 }! - 1; given += 1 }
                if given > Self.atOnce, !patience(i, line) { return }
                guard let p = piece(i) else { return }
                // up to 64 frames in one go
                let last = min(frame + 63, places[i + 1] - 1, (to - head.count) / room)
                var out = [UInt8](repeating: 0, count: (last - frame + 1) * room)
                for k in frame...last {
                    // a piece shorter than the playlist said repeats its last frame: the ones after it stay in their places
                    let r = p.frames[min(k - places[i], p.frames.count - 1)], o = (k - frame) * room
                    out.replaceSubrange(o..<o + r.count, with: p.data[r])
                }
                let skip = (at - head.count) - frame * room, end = min(out.count, to + 1 - head.count - frame * room)
                guard out.withUnsafeBytes({ line.write(UnsafeRawBufferPointer(rebasing: $0[skip..<end])) }) else { return }
                at += end - skip
            }
        }
    }
}
