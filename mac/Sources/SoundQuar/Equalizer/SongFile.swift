import Foundation

/// The insides of `OneFile`: reading a playlist and the pieces of a stream, and making the beginning of the file they become.
/// Everything is checked against its bounds: damaged data is nil, never a crash.
///
/// The file is an ordinary m4a in which every AAC frame takes the same room, `room` bytes, the most a stereo frame can be; what a
/// frame does not need is zeros after its end, which a decoder does not look at. So the list of frames is known before anything
/// of the song is loaded, and a player can start at any second.
enum SongFile {
    /// 6144 bits a channel, two channels.
    static let room = 1536

    // MARK: The playlist

    struct Playlist: Equatable { var start: URL; var pieces: [URL]; var seconds: [Double] }
    enum Read: Equatable { case song(Playlist), list(URL), unfit }

    /// `unfit`: it is no song we can make a file of (encrypted, mp3 pieces, a live stream...).
    static func playlist(_ text: String, base: URL) -> Read {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.first?.hasPrefix("#EXTM3U") == true else { return .unfit }
        var start: URL?, pieces: [URL] = [], seconds: [Double] = [], next: Double?, best: (Int, URL)?, band: Int?, ended = false
        func inQuotes(_ l: String, _ name: String) -> String? {
            guard let a = l.range(of: name + "=\"") else { return nil }
            return l[a.upperBound...].firstIndex(of: "\"").map { String(l[a.upperBound..<$0]) }
        }
        for l in lines {
            if l.hasPrefix("#EXT-X-STREAM-INF:") {
                band = l.components(separatedBy: CharacterSet(charactersIn: ":,")).first { $0.hasPrefix("BANDWIDTH=") }.flatMap { Int($0.dropFirst(10)) } ?? 0
            } else if l.hasPrefix("#EXT-X-MAP:") {
                guard start == nil, !l.contains("BYTERANGE"), let u = inQuotes(l, "URI") else { return .unfit }
                start = URL(string: u, relativeTo: base)?.absoluteURL
            } else if l.hasPrefix("#EXTINF:") {
                guard let s = Double(l.dropFirst(8).prefix { $0 != "," }), s.isFinite, s > 0 else { return .unfit }
                next = s
            } else if l.hasPrefix("#EXT-X-ENDLIST") { ended = true
            } else if l.hasPrefix("#EXT-X-KEY:") { if !l.contains("METHOD=NONE") { return .unfit }
            } else if l.hasPrefix("#EXT-X-BYTERANGE") || l.hasPrefix("#EXT-X-DISCONTINUITY") { return .unfit
            } else if !l.hasPrefix("#") {
                guard let u = URL(string: l, relativeTo: base)?.absoluteURL else { return .unfit }
                if let b = band { if b > best?.0 ?? -1 { best = (b, u) }; band = nil }
                else if let s = next { pieces.append(u); seconds.append(s); next = nil } else { return .unfit }
            }
        }
        if let best, pieces.isEmpty { return .list(best.1) }
        guard let start, !pieces.isEmpty, ended else { return .unfit }
        return .song(Playlist(start: start, pieces: pieces, seconds: seconds))
    }

    // MARK: Boxes of an mp4

    struct Box { var kind: String; var from: Int; var to: Int }          // from: after the box's head

    static func number(_ d: [UInt8], _ at: Int, _ size: Int = 4) -> Int? {
        guard at >= 0, at + size <= d.count else { return nil }
        return d[at..<at + size].reduce(0) { $0 << 8 | Int($1) }
    }
    static func boxes(_ d: [UInt8], _ from: Int, _ to: Int) -> [Box]? {
        var out: [Box] = [], at = from
        while at < to {
            guard at + 8 <= to, var size = number(d, at) else { return nil }
            var head = 8
            if size == 1 { guard at + 16 <= to, d[at + 8] < 0x40, let s = number(d, at + 8, 8) else { return nil }; size = s; head = 16 } else if size == 0 { size = to - at }
            guard size >= head, size <= to - at else { return nil }
            out.append(Box(kind: String(decoding: d[at + 4..<at + 8], as: UTF8.self), from: at + head, to: at + size))
            at += size
        }
        return out
    }
    static func find(_ d: [UInt8], _ path: [String]) -> Box? {
        var from = 0, to = d.count, b: Box?
        for k in path {
            guard let x = boxes(d, from, to)?.first(where: { $0.kind == k }) else { return nil }
            b = x; from = x.from; to = x.to
        }
        return b
    }

    // MARK: The first piece: what kind of sound it is

    struct Start: Equatable {
        var rate: Int                       // ticks a second
        var frame: Int?                     // ticks of one frame, when it says so
        var kind: [UInt8]                   // the whole `stsd` box: it goes into the new file as it is
    }
    static func start(_ d: [UInt8]) -> Start? {
        let media = ["moov", "trak", "mdia"]
        guard let m = find(d, media + ["mdhd"]), let version = number(d, m.from, 1), let rate = number(d, m.from + (version == 1 ? 20 : 12)), (8000...96_000).contains(rate),
              let s = find(d, media + ["minf", "stbl", "stsd"]), number(d, s.from + 4) == 1,
              let e = boxes(d, s.from + 8, s.to)?.first, e.kind == "mp4a", let channels = number(d, e.from + 16, 2), (1...2).contains(channels) else { return nil }
        let t = find(d, ["moov", "mvex", "trex"]).flatMap { number(d, $0.from + 12) }
        return Start(rate: rate, frame: t.flatMap { $0 > 0 ? $0 : nil }, kind: Array(d[s.from - 8..<s.to]))
    }

    // MARK: A piece of the song

    /// Frames of one piece: where each lies in `data`.
    struct Piece: Equatable { var data: [UInt8]; var frames: [Range<Int>]; var frame: Int?; var at: Int? }

    static func piece(_ d: [UInt8]) -> Piece? {
        guard let top = boxes(d, 0, d.count) else { return nil }
        var frames: [Range<Int>] = [], length: Int?, begins: Int?, moof: Box?
        for b in top {
            if b.kind == "moof" { moof = b; continue }
            guard b.kind == "mdat", let m = moof else { continue }
            moof = nil
            guard let traf = boxes(d, m.from, m.to)?.first(where: { $0.kind == "traf" }), let parts = boxes(d, traf.from, traf.to), let head = parts.first(where: { $0.kind == "tfhd" }),
                  let flags = number(d, head.from) else { return nil }
            var p = head.from + 8, usual: Int?
            if flags & 1 != 0 { p += 8 }
            if flags & 2 != 0 { p += 4 }
            if flags & 8 != 0 { length = length ?? number(d, p); p += 4 }
            if flags & 16 != 0 { usual = number(d, p) }
            if begins == nil, let t = parts.first(where: { $0.kind == "tfdt" }) { begins = number(d, t.from + 4, number(d, t.from, 1) == 1 ? 8 : 4) }
            var at = b.from
            for run in parts where run.kind == "trun" {
                guard let f = number(d, run.from), let n = number(d, run.from + 4), n <= 100_000 else { return nil }
                var q = run.from + 8 + (f & 1 != 0 ? 4 : 0) + (f & 4 != 0 ? 4 : 0)
                for _ in 0..<n {
                    if f & 0x100 != 0 { length = length ?? number(d, q); q += 4 }
                    var size = usual
                    if f & 0x200 != 0 { size = number(d, q); q += 4 }
                    if f & 0x400 != 0 { q += 4 }
                    if f & 0x800 != 0 { q += 4 }
                    guard q <= run.to, let size, size > 0, size <= room, at + size <= b.to else { return nil }
                    frames.append(at..<at + size)
                    at += size
                }
            }
        }
        return frames.isEmpty ? nil : Piece(data: d, frames: frames, frame: length.flatMap { $0 > 0 ? $0 : nil }, at: begins)
    }

    // MARK: The beginning of the file

    /// Everything before the first frame. nil: longer than such a file can be (18 hours).
    static func head(_ s: Start, frame: Int, frames n: Int) -> [UInt8]? {
        guard n > 0, n <= (Int(UInt32.max) - 1_000_000) / room, n * frame <= Int(UInt32.max) else { return nil }
        func u32(_ v: Int...) -> [UInt8] { v.flatMap { [UInt8($0 >> 24 & 255), UInt8($0 >> 16 & 255), UInt8($0 >> 8 & 255), UInt8($0 & 255)] } }
        func box(_ k: String, _ parts: [UInt8]...) -> [UInt8] { let b = parts.flatMap { $0 }; return u32(b.count + 8) + Array(k.utf8) + b }
        let zero = { (k: Int) in [UInt8](repeating: 0, count: k) }
        let all = n * frame, group = 64, groups = (n + group - 1) / group, tail = n % group
        let still = u32(0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000)
        let runs = tail == 0 || groups == 1 ? u32(1, 1, tail == 0 ? group : tail, 1) : u32(2, 1, group, 1, groups, tail, 1)
        func moov(_ first: Int) -> [UInt8] {
            var places = u32(0, groups)
            places.reserveCapacity(8 + groups * 4)
            for g in 0..<groups { places += u32(first + g * group * room) }
            let table = box("stbl", s.kind, box("stts", u32(0, 1, n, frame)), box("stsc", u32(0), runs), box("stsz", u32(0, room, n)), box("stco", places))
            let media = box("minf", box("smhd", zero(8)), box("dinf", box("dref", u32(0, 1), box("url ", u32(1)))), table)
            return box("moov", box("mvhd", u32(0, 0, 0, s.rate, all, 0x10000, 0x0100_0000, 0, 0), still, zero(24), u32(2)),
                       box("trak", box("tkhd", u32(3, 0, 0, 1, 0, all, 0, 0, 0, 0x0100_0000), still, zero(8)),
                           box("mdia", box("mdhd", u32(0, 0, 0, s.rate, all, 0x55C4_0000)), box("hdlr", u32(0, 0), Array("soun".utf8), zero(13)), media)))
        }
        let kind = box("ftyp", Array("M4A ".utf8), u32(0), Array("M4A mp42isom".utf8))
        let size = kind.count + moov(0).count + 8
        return kind + moov(size) + u32(n * room + 8) + Array("mdat".utf8)
    }

    /// Where each piece begins, counted in frames; the last number is the end. Each place comes from the seconds before it, so
    /// rounding never adds up.
    static func places(_ seconds: [Double], rate: Int, frame: Int) -> [Int] {
        var t = 0.0
        return [0] + seconds.map { t += $0; return Int((t * Double(rate) / Double(frame)).rounded()) }
    }
}
