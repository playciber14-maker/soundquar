import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// An invented HLS stream for the self-test: a sound made here, packed the way SoundCloud packs its songs (fragmented mp4, AAC),
/// and a server on this computer that gives it out, refuses expired addresses and can be "unplugged".
final class PretendStream: @unchecked Sendable {
    struct Made { var start = Data(); var pieces: [Data] = []; var seconds: [Double] = [] }

    /// `sample(frame, channel)`; pieces of about `cut` seconds.
    static func make(seconds: Double, cut: Double, rate: Double = 44100, sample: (Int, Int) -> Float) -> Made? {
        final class Catcher: NSObject, AVAssetWriterDelegate, @unchecked Sendable {
            var made = Made()
            func assetWriter(_ w: AVAssetWriter, didOutputSegmentData d: Data, segmentType t: AVAssetSegmentType, segmentReport r: AVAssetSegmentReport?) {
                if t == .initialization { made.start = d } else { made.pieces.append(d); made.seconds.append(r?.trackReports.first?.duration.seconds ?? 0) }
            }
        }
        let catcher = Catcher(), w = AVAssetWriter(contentType: .mpeg4Movie)
        w.outputFileTypeProfile = .mpeg4AppleHLS
        w.preferredOutputSegmentInterval = CMTime(seconds: cut, preferredTimescale: 600)
        w.initialSegmentStartTime = .zero
        w.delegate = catcher
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000])
        w.add(input)
        guard w.startWriting(), let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true) else { return nil }
        w.startSession(atSourceTime: .zero)
        let all = Int(seconds * rate), block = 4096
        var at = 0
        while at < all {
            let n = min(block, all - at)
            guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)), let p = b.floatChannelData?[0] else { return nil }
            b.frameLength = AVAudioFrameCount(n)
            for i in 0..<n { p[2 * i] = sample(at + i, 0); p[2 * i + 1] = sample(at + i, 1) }
            var s: CMSampleBuffer?
            CMAudioSampleBufferCreateWithPacketDescriptions(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
                                                            sampleCount: n, presentationTimeStamp: CMTime(value: CMTimeValue(at), timescale: CMTimeScale(rate)), packetDescriptions: nil, sampleBufferOut: &s)
            guard let s, CMSampleBufferSetDataBufferFromAudioBufferList(s, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList) == noErr else { return nil }
            while !input.isReadyForMoreMediaData { usleep(1000) }
            guard input.append(s) else { return nil }
            at += n
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        w.finishWriting { done.signal() }
        done.wait()
        return w.status == .completed && !catcher.made.pieces.isEmpty ? catcher.made : nil
    }

    let made: Made
    private let lock = NSLock()
    private var door: LocalDoor!
    private var good = "a", unplugged = false
    private var counts: [String: Int] = [:]

    init?(_ m: Made) {
        made = m
        guard let d = LocalDoor("pretend-stream", serve: { [weak self] in self?.serve($0) }) else { return nil }
        door = d
    }
    deinit { door?.stop() }

    /// Addresses with another key are "expired" (403).
    var key: String { get { lock.withLock { good } } set { lock.withLock { good = newValue } } }
    /// No connection: every caller is hung up on.
    var down: Bool { get { lock.withLock { unplugged } } set { lock.withLock { unplugged = newValue } } }
    /// How often something was asked for ("play.m3u8", "3.m4s").
    func asked(_ name: String) -> Int { lock.withLock { counts[name] ?? 0 } }

    /// `kind`: song; long (its pieces over and over, `times` rounds); odd (a list the equalizer's file cannot be made of, which
    /// AVPlayer plays).
    func url(_ kind: String = "song") -> URL { URL(string: "http://127.0.0.1:\(door.port)/\(key)/\(kind)/play.m3u8")! }

    static let times = 90
    static func list(_ m: Made, _ kind: String) -> String {
        var t = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(Int((m.seconds.max() ?? 1).rounded(.up)))\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-MAP:URI=\"start.mp4\"\n"
        if kind == "odd" { t += "#EXT-X-DISCONTINUITY\n" }
        for round in 0..<(kind == "long" ? times : 1) { for (i, s) in m.seconds.enumerated() { t += "#EXTINF:\(String(format: "%.6f", s)),\n\(round * m.seconds.count + i).m4s\n" } }
        return t + "#EXT-X-ENDLIST\n"
    }

    /// Piece `i`; in later rounds of the long song its clock is moved on.
    private func piece(_ i: Int) -> Data {
        let d = made.pieces[i % made.pieces.count], round = i / made.pieces.count
        guard round > 0 else { return d }
        var b = [UInt8](d)
        func add(_ at: Int, _ size: Int, _ ticks: Int) {
            guard let v = SongFile.number(b, at, size) else { return }
            for k in 0..<size { b[at + k] = UInt8((v + ticks) >> (8 * (size - 1 - k)) & 255) }
        }
        let ticks = Int((made.seconds.reduce(0, +) * Double(round) * 44100).rounded())
        for t in SongFile.boxes(b, 0, b.count) ?? [] {
            if t.kind == "sidx" { add(t.from + 12, b[t.from] == 1 ? 8 : 4, ticks) }
            if t.kind == "moof", let traf = SongFile.boxes(b, t.from, t.to)?.first(where: { $0.kind == "traf" }), let f = SongFile.boxes(b, traf.from, traf.to)?.first(where: { $0.kind == "tfdt" }) { add(f.from + 4, b[f.from] == 1 ? 8 : 4, ticks) }
        }
        return Data(b)
    }

    private func serve(_ line: Line) {
        line.readTimeout(10)
        guard let head = line.readHead(max: 16_384), !down else { return }
        let p = head.split(separator: " ").dropFirst().first.map(String.init)?.split(separator: "/").map(String.init) ?? []
        func answer(_ status: String, _ type: String, _ d: Data) {
            guard line.write("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(d.count)\r\nConnection: close\r\n\r\n") else { return }
            d.withUnsafeBytes { _ = line.write($0) }
        }
        guard p.count == 3 else { answer("404 Not Found", "text/plain", Data()); return }
        lock.withLock { counts[p[2], default: 0] += 1 }
        guard p[0] == key else { answer("403 Forbidden", "text/plain", Data()); return }
        switch p[2] {
        case "play.m3u8": answer("200 OK", "application/vnd.apple.mpegurl", Data(Self.list(made, p[1]).utf8))
        case "start.mp4": answer("200 OK", "video/mp4", made.start)
        default:
            guard let i = Int(p[2].dropLast(4)) else { answer("404 Not Found", "text/plain", Data()); return }
            answer("200 OK", "video/iso.segment", piece(i))
        }
    }
}
