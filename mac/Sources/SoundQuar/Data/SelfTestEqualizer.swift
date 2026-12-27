import AVFoundation
import Foundation

/// The equalizer (0.16.0): its numbers against the table both versions share, its settings, the filters, and the way from a
/// stream through one file and the filters to the loudspeaker (with an invented stream on this computer).
extension SelfTest {
    @MainActor static func equalizerCheck() {
        curveCheck()
        settingsCheck()
        modelCheck()
        boardCheck()
        panelCheck()
        filterCheck()
        songFileCheck()
        equalizerSoundCheck(route: false)
    }

    /// The parts that play and wait for it; they run side by side in two shares.
    @MainActor static func equalizerSoundCheck(route: Bool) {
        guard let made = PretendStream.make(seconds: 6, cut: 1, sample: { i, ch in 0.25 * sin(Float(i) * 2 * .pi * (ch == 0 ? 1000 : 1500) / 44100) }), let s = PretendStream(made) else { check(false, "equalizer: the invented stream was not made"); return }
        if route { routeCheck(s); playbackCheck(s) } else { oneFileCheck(s); troubleCheck(s) }
    }

    private static func near(_ a: Double, _ b: Double, _ e: Double) -> Bool { abs(a - b) <= e }

    // MARK: Numbers

    private static func curveCheck() {
        check(Equalizer.bands.count == 10 && Equalizer.labels.count == 10 && Set(Equalizer.ready.map(\.key)).count == 9 && Set(Equalizer.ready.map(\.name)).count == 9, "eq: ten bands, nine presets")
        for p in Equalizer.ready {
            let x = Equalizer.solve(p.gains), q = Equalizer.quieter(x)
            check(zip(Equalizer.bands, p.gains).allSatisfy { near(Equalizer.lift(x, at: $0), $1, 0.05) }, "eq: \(p.name): the curve goes through every slider")
            check(Equalizer.grid.allSatisfy { Equalizer.lift(x, at: $0) - q <= 0.001 }, "eq: \(p.name): nothing gets louder than the song was")
        }
        guard let path = ProcessInfo.processInfo.environment["SQ_EQ_CASES"] else { print("NOTE: no SQ_EQ_CASES, the table of equalizer examples was not checked"); return }
        guard let d = FileManager.default.contents(atPath: path), let t = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let presets = t["presets"] as? [[String: Any]], let curves = t["curves"] as? [[String: Any]], let names = t["names"] as? [[Any]], let tidy = t["tidy"] as? [[Double]] else { check(false, "eq: the table cannot be read"); return }
        check(presets.count == 9 && zip(presets, Equalizer.ready).allSatisfy { $0["key"] as? String == $1.key && $0["name"] as? String == $1.name && $0["gains"] as? [Double] == $1.gains }, "eq table: the same presets")
        var off = 0.0, n = 0
        for c in curves {
            guard let g = c["gains"] as? [Double], let s = c["strengths"] as? [Double], let q = c["quieter"] as? Double, let l = c["lift"] as? [String: [[Double]]] else { check(false, "eq table: a broken line"); return }
            let x = Equalizer.solve(g)
            off = max(off, abs(Equalizer.quieter(x) - q), zip(x, s).map { abs($0 - $1) }.max() ?? 9)
            for (rate, all) in l { for e in all { off = max(off, abs(Equalizer.lift(x, at: e[0], rate: Double(rate)!) - e[1])); n += 1 } }
        }
        check(off < 0.003 && n == curves.count * 24 && curves.count >= 19, "eq table: \(curves.count) curves, \(n) places, off by \(off) dB")
        for c in names { let got = Equalizer.name(c[0] as! String, taken: c[1] as! [String]); check(got == c[2] as? String, "eq table: name «\(c[0])» is «\(got)»") }
        for c in tidy { check(Equalizer.tidy(c[0]) == c[1], "eq table: \(c[0]) is \(Equalizer.tidy(c[0]))") }
        check(Equalizer.tidy(.nan) == 0 && Equalizer.tidy(.infinity) == 0 && Equalizer.tidy([1, 2]) == nil, "eq: nonsense is no slider")
    }

    private static func settingsCheck() {
        var s = EqualizerSettings()
        check(!s.on && s.chosen == "flat" && !s.unsaved && EqualizerSettings(json: nil) == s, "eq settings: off and even at first")
        s.choose("bass")
        check(s.on && s.gains == Equalizer.ready[1].gains && !s.unsaved, "eq settings: a preset turns it on")
        s.move(0, to: 7.3)
        check(s.gains[0] == 7.5 && s.chosen == nil && s.unsaved && Equalizer.ready[1].gains[0] == 5, "eq settings: a moved ready preset becomes an unsaved one")
        s.move(99, to: 3); s.choose("nothing like it")
        check(s.gains[0] == 7.5, "eq settings: no such band, no such preset")
        check(s.save(as: "  Мой бас ", id: "1") && s.chosen == "1" && !s.unsaved && s.own.first?.name == "Мой бас", "eq settings: saved under a name")
        s.move(1, to: -20)
        check(s.changed && s.unsaved && s.gains[1] == -12 && s.own[0].gains[1] == 5, "eq settings: an own preset, moved, is not saved by itself")
        s.overwrite()
        check(!s.changed && s.own[0].gains[1] == -12, "eq settings: overwritten")
        check(s.save(as: "мой бас", id: "2") && s.own[1].name == "мой бас 2", "eq settings: two of one name")
        s.rename("2", to: "мой бас 2")
        check(s.own[1].name == "мой бас 2", "eq settings: its own name is not taken")
        s.rename("2", to: "  "); s.rename("no", to: "x")
        check(s.own[1].name == "Мой набор", "eq settings: an empty name")
        check(!s.save(as: "x", id: "2") && !s.save(as: "x", id: "rock") && s.own.count == 2, "eq settings: an id is used once")
        check(EqualizerSettings(json: s.json) == s, "eq settings: comes back from the disk as it was")
        let g = s.gains
        s.delete("2")
        check(s.own.count == 1 && s.chosen == nil && s.gains == g && s.on, "eq settings: after deleting the sliders stay")
        for i in 0..<40 { s.save(as: "n\(i)", id: "n\(i)") }
        check(s.own.count == 20 && s.full && !s.save(as: "one more"), "eq settings: twenty at most")
        var e = s; e.choose("trap"); e.on = false
        check(EqualizerSettings(json: e.json) == e, "eq settings: off with a preset comes back")

        let flat = #"[0,0,0,0,0,0,0,0,0,0]"#, one = #"[1,1,1,1,1,1,1,1,1,1]"#
        for bad in ["", "{", "[]", "null", "7", #"{"on":true}"#, #"{"on":true,"gains":[1,2]}"#, #"{"on":true,"gains":"x"}"#] { let r = EqualizerSettings(json: bad); check(!r.on && r.gains == Equalizer.ready[0].gains, "eq settings: damaged data turns it off: \(bad)") }
        let r = EqualizerSettings(json: #"{"on":true,"gains":[99,-99,0.2,null,"a",1,1,1,1,1],"chosen":"rock","own":[{"id":"a","name":"","gains":\#(flat)},{"id":"a","name":"second","gains":\#(flat)},{"id":"rock","name":"x","gains":\#(flat)},{"id":"b","name":"b"},5,{"id":"c","name":"Рок","gains":\#(one)}]}"#)
        check(r.on && r.gains == [12, -12, 0, 0, 0, 1, 1, 1, 1, 1] && r.chosen == nil && r.own.map(\.id) == ["a", "c"] && r.own.map(\.name) == ["Мой набор", "Рок 2"], "eq settings: what can be read of damaged data stays (\(r))")
        let many = (0..<50).map { #"{"id":"i\#($0)","name":"n\#($0)","gains":\#(one)}"# }.joined(separator: ",")
        check(EqualizerSettings(json: "{\"gains\":\(one),\"chosen\":\"i3\",\"own\":[\(many)]}").own.count == 20, "eq settings: no more than twenty come back")
    }

    @MainActor private static func modelCheck() {
        var disk: String?, writes = 0, turned = 0
        let m = EqualizerModel(load: { disk }, save: { disk = $0; writes += 1 })
        m.turnedOn = { turned += 1 }
        check(m.quieter == 0 && writes == 0, "eq model: nothing at first")
        m.change { $0.choose("bass") }
        check(near(m.quieter, 5.128, 0.01) && writes == 1 && turned == 1, "eq model: heard, written, the player is told")
        for i in 0..<10 { m.change(done: false) { $0.move(9, to: Double(i)) } }
        check(writes == 1 && m.settings.gains[9] == 9, "eq model: nothing is written while a slider is dragged")
        m.change { _ in }
        check(writes == 2 && EqualizerSettings(json: disk) == m.settings && turned == 1, "eq model: written when the hand lets go")
        m.change { _ in }
        check(writes == 2, "eq model: the same is not written twice")
        m.change { $0.on = false }
        check(m.quieter == 0 && turned == 1 && writes == 3, "eq model: off")
        let again = EqualizerModel(load: { disk }, save: { _ in })
        check(again.settings == m.settings, "eq model: the next start")
        check(EqualizerModel.note(quieter: 5.128) == "Громкость снижена на 5 дБ, чтобы не хрипело." && EqualizerModel.note(quieter: 0.3) == nil, "eq model: what it says about the loudness")
    }

    // MARK: The filters

    private static func run(_ f: EqualizerFilter, _ d: inout [Float], channels: Int = 1, block: Int = 512) {
        let frames = d.count / channels
        d.withUnsafeMutableBufferPointer { p in
            let base = p.baseAddress!
            var at = 0
            while at < frames { let n = min(block, frames - at), from = at; f.process(frames: n, stride: channels) { base + from * channels + $0 }; at += n }
        }
    }
    /// How loud `hz` is in the last `n` samples.
    private static func level(_ d: [Float], _ hz: Double, _ rate: Double, last n: Int) -> Double {
        var a = 0.0, b = 0.0, w = 0.0
        for i in 0..<n { let h = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(n)), x = Double(d[d.count - n + i]) * h, t = 2 * .pi * hz * Double(i) / rate; a += x * cos(t); b += x * sin(t); w += h }
        return 2 * (a * a + b * b).squareRoot() / w
    }

    private static func filterCheck() {
        // each preset at each band, two rates
        var off = 0.0
        for rate in [44100.0, 48000] {
            for g in Equalizer.ready.map(\.gains) + [[12, -12, 0, 0, 12, 0, 0, -12, 0, 6]] {
                let s = EqualizerSound(), x = Equalizer.solve(g), q = s.set(g)
                for hz in Equalizer.bands {
                    var d = (0..<Int(rate / 2)).map { Float(0.05 * sin(2 * .pi * hz * Double($0) / rate)) }
                    run(EqualizerFilter(s, rate: rate, channels: 1), &d)
                    off = max(off, abs(20 * log10(level(d, hz, rate, last: Int(rate / 4)) / 0.05) - (Equalizer.lift(x, at: hz, rate: rate) - q)))
                }
            }
        }
        check(off < 0.1, "eq filter: every frequency is as loud as the sliders say (off by \(off) dB)")

        // even or off: not one bit changes
        var g = SplitMix(7)
        let noise = (0..<20_000).map { _ in Float(g.next()) }
        for set in [Equalizer.ready[0].gains, nil] {
            let s = EqualizerSound(); s.set(set)
            var d = noise
            run(EqualizerFilter(s, rate: 44100, channels: 2), &d, channels: 2)
            check(d == noise, "eq filter: even and off leave the sound as it is")
        }

        // songs at the very limit: a square wave and noise through every preset and the wildest curves
        var top: Float = 0, wild: Float = 0
        for (i, p) in (Equalizer.ready.map(\.gains) + [Array(repeating: 12, count: 10), [12, -12, 12, -12, 12, -12, 12, -12, 12, -12], [12, 12, 12, 12, 12, -12, -12, -12, -12, -12]]).enumerated() {
            for hz in [55.0, 440] {
                let s = EqualizerSound(); s.set(p)
                var d = (0..<22_050).map { Float(sin(2 * .pi * hz * Double($0) / 44100) >= 0 ? 1 : -1) } + noise
                run(EqualizerFilter(s, rate: 44100, channels: 1), &d)
                let m = d.map(abs).max()!
                if i < 9 { top = max(top, m) } else { wild = max(wild, m) }
            }
        }
        check(top <= 1 && wild <= 1 && top > 0.5, "eq filter: nothing goes over the limit (\(top), \(wild))")

        // a change of preset and turning off do not click: no corner in a smooth wave sharper than the wave's own
        let s = EqualizerSound(), rate = 44100.0
        s.set(Equalizer.ready[1].gains)
        let f = EqualizerFilter(s, rate: rate, channels: 1)
        var all: [Float] = [], corner = 0.0
        for (i, set) in [Equalizer.ready[1].gains, Equalizer.ready[6].gains, nil, Equalizer.ready[8].gains, Equalizer.ready[7].gains].enumerated() {
            if i > 0 { s.set(set) }
            var d = (0..<13_000).map { Float(0.6 * sin(2 * .pi * 90 * Double(i * 13_000 + $0) / rate)) }
            run(f, &d, block: 471)
            all += d
        }
        for i in 2..<all.count { corner = max(corner, abs(Double(all[i]) - 2 * Double(all[i - 1]) + Double(all[i - 2]))) }
        let own = 0.6 * pow(2 * .pi * 90 / rate, 2) * 1.6
        check(corner < own * 1.6, "eq filter: no click when the setting changes (\(corner) against \(own))")
        // dragging a slider: sixty changes a second
        let t = EqualizerSound(); t.set(Equalizer.ready[0].gains)
        let h = EqualizerFilter(t, rate: rate, channels: 1)
        var drag: [Float] = [], sharp = 0.0
        for i in 0..<80 {
            var v = Equalizer.ready[0].gains; v[1] = Equalizer.tidy(Double(i) * 0.15); t.set(v)
            var d = (0..<735).map { Float(0.6 * sin(2 * .pi * 90 * Double(i * 735 + $0) / rate)) }
            run(h, &d, block: 735); drag += d
        }
        for i in 2..<drag.count { sharp = max(sharp, abs(Double(drag[i]) - 2 * Double(drag[i - 1]) + Double(drag[i - 2]))) }
        check(sharp < own * 1.6, "eq filter: no click while a slider is dragged (\(sharp) against \(own))")

        // turned off in the middle: after the change the sound is the song itself again
        let o = EqualizerSound(); o.set(Equalizer.ready[3].gains)
        let k = EqualizerFilter(o, rate: rate, channels: 1)
        var a = noise; run(k, &a); o.set(nil)
        var b = noise; run(k, &b)
        check(a != noise && Array(b[EqualizerFilter.change...]) == Array(noise[EqualizerFilter.change...]), "eq filter: turned off, the song is untouched")

        // the size of the blocks and the way the channels lie do not matter
        let one = EqualizerSound(); one.set(Equalizer.ready[2].gains)
        var x = noise, y = noise
        run(EqualizerFilter(one, rate: rate, channels: 2), &x, channels: 2, block: 10_000)
        run(EqualizerFilter(one, rate: rate, channels: 2), &y, channels: 2, block: 37)
        var left = stride(from: 0, to: noise.count, by: 2).map { noise[$0] }
        run(EqualizerFilter(one, rate: rate, channels: 1), &left)
        check(x == y && left == stride(from: 0, to: x.count, by: 2).map { x[$0] }, "eq filter: small and large blocks, one and two channels give the same")
    }

    private struct SplitMix {
        var s: UInt64
        init(_ seed: UInt64) { s = seed }
        mutating func bits() -> UInt64 { s &+= 0x9E37_79B9_7F4A_7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
        mutating func next() -> Double { Double(bits() >> 11) / Double(1 << 53) * 2 - 1 }
    }

    // MARK: The song as one file

    private static func songFileCheck() {
        let base = URL(string: "https://a.example/x/play.m3u8?k=1")!
        let good = "#EXTM3U\r\n#EXT-X-VERSION:7\n#EXT-X-MAP:URI=\"init.mp4?s=2\"\n#EXTINF:9.98,title\n1.m4s?q=1\n#EXTINF:3,\nhttps://b.example/2.m4s\n#EXT-X-ENDLIST\n"
        check(SongFile.playlist(good, base: base) == .song(.init(start: URL(string: "https://a.example/x/init.mp4?s=2")!, pieces: [URL(string: "https://a.example/x/1.m4s?q=1")!, URL(string: "https://b.example/2.m4s")!], seconds: [9.98, 3])), "song file: a playlist")
        check(SongFile.playlist("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=96000,CODECS=\"mp4a\"\nlow.m3u8\n#EXT-X-STREAM-INF:CODECS=\"mp4a\",BANDWIDTH=160000\nhigh.m3u8\n", base: base) == .list(URL(string: "https://a.example/x/high.m3u8")!), "song file: the best of a list of lists")
        for (what, bad) in [("empty", ""), ("a web page", "<html>"), ("locked", good.replacingOccurrences(of: "#EXTINF:3", with: "#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"k\"\n#EXTINF:3")), ("mp3 pieces", good.replacingOccurrences(of: "#EXT-X-MAP:URI=\"init.mp4?s=2\"\n", with: "")),
                            ("without an end", good.replacingOccurrences(of: "#EXT-X-ENDLIST\n", with: "")), ("parts of a file", good.replacingOccurrences(of: "#EXTINF:3,", with: "#EXTINF:3,\n#EXT-X-BYTERANGE:5@0")), ("a piece without a length", good.replacingOccurrences(of: "#EXTINF:3,\n", with: "")),
                            ("glued", good.replacingOccurrences(of: "#EXTINF:3,", with: "#EXT-X-DISCONTINUITY\n#EXTINF:3,")), ("no pieces", "#EXTM3U\n#EXT-X-MAP:URI=\"a\"\n#EXT-X-ENDLIST\n"), ("a strange length", good.replacingOccurrences(of: "#EXTINF:3", with: "#EXTINF:nan"))] {
            check(SongFile.playlist(bad, base: base) == .unfit, "song file: unfit: \(what)")
        }
        check(SongFile.playlist(good.replacingOccurrences(of: "#EXTINF:3", with: "#EXT-X-KEY:METHOD=NONE\n#EXTINF:3"), base: base) != .unfit, "song file: METHOD=NONE is no lock")
        check(SongFile.places([10.0078, 9.98, 1], rate: 44100, frame: 1024) == [0, 431, 861, 904], "song file: places do not add up their roundings")
    }

    @MainActor private static func oneFileCheck(_ s: PretendStream) {
        let m = s.made
        guard let start = SongFile.start([UInt8](m.start)), let first = SongFile.piece([UInt8](m.pieces[0])) else { check(false, "song file: the invented stream cannot be read"); return }
        check(start.rate == 44100 && m.pieces.count >= 5 && first.frames.count > 30, "song file: the start (\(start.rate) Hz) and a piece (\(first.frames.count) frames)")
        // damaged pieces: nil or something inside its bounds, never a crash
        var g = SplitMix(3), broken = 0, wrong = 0
        let p0 = [UInt8](m.pieces[0].prefix(6000)), s0 = [UInt8](m.start)
        for i in 0..<6000 {
            var d = i % 2 == 0 ? p0 : s0
            for _ in 0..<(1 + i % 5) { d[Int(g.bits() % UInt64(min(d.count, 900)))] = UInt8(truncatingIfNeeded: g.bits()) }
            if i % 3 == 0 { d = Array(d.prefix(Int(g.bits() % UInt64(d.count)))) }
            if let p = SongFile.piece(d) { if p.frames.contains(where: { $0.upperBound > d.count || $0.count > SongFile.room }) { wrong += 1 } } else { broken += 1 }
            if let x = SongFile.start(d), x.kind.count > d.count { wrong += 1 }
        }
        check(wrong == 0 && broken > 1000, "song file: damaged pieces are refused (\(broken) of 6000)")

        // the whole file, as a player would get it
        let files = OneFile()
        guard let song = wait({ try? await files.open(s.url()) }) else { check(false, "one file: does not open"); return }
        song.heard(1000)
        guard let whole = ask(song.url), whole.data.count == song.size else { check(false, "one file: the whole file does not come"); return }
        check(whole.code == 200 && SongFile.find([UInt8](whole.data), ["moov", "trak", "mdia", "minf", "stbl", "stco"]) != nil, "one file: \(whole.data.count) bytes with a table of contents")
        let a = temporary("one.m4a", whole.data), b = temporary("own.mp4", m.pieces.reduce(m.start, +))
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let x = decode(a), y = decode(b), n = min(x.count, y.count)
        // the original says how much silence its coder put in front, the file keeps it: the sound is the same, only moved
        let shift = (0..<min(4000, max(1, n))).first { k in n > 60_000 && (0..<400).allSatisfy { abs(x[20_000 + 37 * $0 + k] - y[20_000 + 37 * $0]) < 1e-6 } }
        let same = shift.map { k in (5000..<max(5001, min(y.count, x.count - k) - 5000)).allSatisfy { abs(x[$0 + k] - y[$0]) < 1e-6 } } ?? false
        check(same && n > 200_000, "one file: the sound is the original's (\(x.count) and \(y.count) samples, moved by \(shift ?? -1))")
        // any part of it
        var parts = true
        for i in 0..<40 {
            let from = i == 0 ? 0 : Int(g.bits() % UInt64(song.size)), to = min(song.size - 1, from + Int(g.bits() % 9000))
            let r = ask(song.url, "bytes=\(from)-\(to)")
            if r?.code != 206 || r?.data != whole.data.subdata(in: from..<to + 1) { parts = false }
        }
        check(parts, "one file: any part is the same bytes")
        check(ask(song.url, "bytes=-10")?.data == whole.data.suffix(10) && ask(song.url, "bytes=\(song.size - 5)-")?.data == whole.data.suffix(5) && ask(song.url, "bytes=\(song.size)-")?.code == 416 && ask(song.url, "bytes=x")?.code == 416, "one file: the ends of a part")
        let other = song.url.absoluteString.split(separator: "/").map(String.init)
        check(ask(URL(string: "http://\(other[1])/\(String(other[2].reversed()))/\(other[3])/sound.m4a")!)?.code == 404 && ask(URL(string: "http://\(other[1])/\(other[2])/no/sound.m4a")!)?.code == 404, "one file: without the key nobody gets in")
        song.close()

        // a long song: what a player reads ahead is held back, and goes on as the sound does
        guard let long = wait({ try? await files.open(s.url("long"), from: 200) }) else { check(false, "one file: the long song does not open"); return }
        check(s.asked("0.m4s") > 0 && long.loads == 0, "one file: only the piece that is needed first came")
        final class Got: @unchecked Sendable { var n = 0; var over = false }
        let got = Got(), reader = Thread { got.n = ask(long.url)?.data.count ?? 0; got.over = true }
        long.heard(0); reader.start()
        pump(4) { false }
        let early = long.loads
        long.heard(100); pump(1.5) { false }
        let later = long.loads
        check((85...110).contains(early) && later > early + 60 && !got.over, "one file: reading ahead waits for the sound (\(early), then \(later) pieces of \(m.pieces.count * PretendStream.times))")
        long.close()
        pump(4) { files.connections == 0 }
        check(files.connections == 0, "one file: nothing is left open (\(files.connections))")
    }

    private static func temporary(_ name: String, _ d: Data) -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("sq-selftest-\(ProcessInfo.processInfo.processIdentifier)-\(name)")
        try? d.write(to: u)
        return u
    }
    private static func decode(_ u: URL) -> [Float] {
        guard let f = try? AVAudioFile(forReading: u), let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: b)) != nil, let p = b.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: p[0], count: Int(b.frameLength)))
    }
    private static func ask(_ u: URL, _ range: String? = nil) -> (code: Int, data: Data)? {
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData)
        if let range { r.setValue(range, forHTTPHeaderField: "Range") }
        final class Box: @unchecked Sendable { var v: (Int, Data)? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: r) { d, a, _ in if let d, let c = (a as? HTTPURLResponse)?.statusCode { box.v = (c, d) }; done.signal() }.resume()
        return done.wait(timeout: .now() + 8) == .success ? box.v : nil
    }
    @MainActor private static func wait<T: Sendable>(_ work: @escaping @Sendable () async -> T?) -> T? {
        var over = false, out: T?
        Task { @MainActor in out = await work(); over = true }
        pump(8) { over }
        return out
    }

    // MARK: The player with the equalizer

    @MainActor private final class Setup {
        let sound = EqualizerSound(), meter = EqualizerSound.Meter(), player: NativePlayer
        var on: Bool, asked = 0
        init(_ gains: [Double]?, on: Bool = true, files: OneFile = OneFile(), policy: RetryPolicy = RetryPolicy(delays: [0.05, 0.1, 0.2], stallTimeout: 4)) {
            self.on = on
            sound.meter = meter; sound.set(on ? gains : nil)
            player = NativePlayer(policy: policy, files: files)
            player.setVolume(0)
            player.equalizer = sound
            player.equalizerOn = { [weak self] in self?.on == true }
        }
        func load(startAt: Double = 0, autoplay: Bool = true, _ url: @escaping @MainActor () -> URL) { player.load(startAt: startAt, autoplay: autoplay) { [weak self] in self?.asked += 1; return url() } }
        /// The loudness after the filters against before, in dB, over the next moments.
        func change() -> Double {
            SelfTest.pump(0.25) { false }; meter.reset(); SelfTest.pump(1.5) { self.meter.frames > 12_000 }
            return meter.before > 0 ? 20 * log10(Double(meter.after / meter.before)) : -99
        }
    }

    @MainActor private static func routeCheck(_ s: PretendStream) {
        do {                                            // on from the start
            let e = Setup(Equalizer.ready[1].gains), p = e.player
            e.load { s.url("long") }
            pump(8) { p.position > 0.3 }
            check(p.equalized && !p.beyondEqualizer && p.status == .playing && near(p.duration, s.made.seconds.reduce(0, +) * Double(PretendStream.times), 0.5), "eq route: a stream plays through the filters (\(p.status), \(p.duration) s)")
            let bass = e.change()
            e.sound.set(Equalizer.ready[6].gains)
            let voice = e.change()
            e.sound.set(nil)
            let off = e.change()
            check(near(bass, -5.13, 0.3) && near(voice, 0, 0.3) && off == 0, "eq route: the tone changes with the preset at once (\(bass), \(voice), \(off) dB)")
            check(e.asked == 1 && s.asked("play.m3u8") > 0, "eq route: without opening the track anew")
            p.pause(); pump(0.3) { false }
            let at = p.currentSeconds; pump(0.5) { false }
            check(p.status == .paused && near(p.currentSeconds, at, 0.01), "eq route: pause")
            p.play(); p.seek(to: 400)
            var least = 400.0
            pump(8) { least = min(least, p.position); return p.position > 400.3 }
            check(p.position > 400.3 && p.position < 403 && p.equalized && least > 399.9, "eq route: a far jump (\(p.position)), without a glance back (\(least))")
            p.seek(to: 100); p.seek(to: 200); p.seek(to: 210)
            pump(8) { p.position > 210.3 }
            check(p.position > 210.3 && p.position < 213, "eq route: the last of several jumps counts (\(p.position))")
            p.stop()
            check(!p.equalized && p.status == .idle, "eq route: stopped")
        }
        do {                                            // to the end and again
            let e = Setup(Equalizer.ready[1].gains), p = e.player
            e.load(startAt: 4.6) { s.url() }
            pump(8) { p.status == .ended }
            check(p.status == .ended, "eq route: begins at a second and plays to the end (\(p.status) at \(p.position))")
            p.play()
            pump(5) { p.status == .playing && p.position > 0.2 && p.position < 2 }
            check(p.position > 0.2 && p.position < 2 && p.equalized && e.asked == 1, "eq route: once more from the start")
            p.stop()
        }
        do {                                            // turned on in the middle
            let e = Setup(Equalizer.ready[1].gains, on: false), p = e.player
            e.load(startAt: 30) { s.url("long") }
            pump(8) { p.position > 30.6 }
            check(!p.equalized && !p.beyondEqualizer && e.meter.frames == 0, "eq route: off: the old way")
            e.on = true; e.sound.set(Equalizer.ready[1].gains)
            let was = p.currentSeconds, t = Date()
            p.reroute()
            var back = 0.0, last = was
            pump(8) { back = max(back, last - p.position); last = p.position; return p.equalized && p.status == .playing && p.position > was + 0.8 }
            let took = Date().timeIntervalSince(t)
            check(p.equalized && p.position > was && p.position < was + took + 0.3 && back < 0.35, "eq route: turned on, it goes on from the same place (from \(was) to \(p.position) in \(took) s, back by \(back))")
            check(near(e.change(), -5.13, 0.3) && e.asked == 1, "eq route: and is heard")
            p.reroute(); pump(0.3) { false }
            check(p.status == .playing && p.equalized, "eq route: turning on twice does nothing")
            p.stop()
        }
        do {                                            // turned on while paused; after the end; just before the end
            let e = Setup(Equalizer.ready[1].gains, on: false), p = e.player
            e.load(startAt: 50, autoplay: false) { s.url("long") }
            pump(8) { p.status == .paused }
            e.on = true; p.reroute()
            pump(8) { p.equalized && p.status == .paused }
            pump(0.4) { false }
            check(p.equalized && p.status == .paused && near(p.currentSeconds, 50, 0.1), "eq route: turned on while paused, it stays paused (\(p.status) at \(p.currentSeconds))")
            p.stop()
            let e2 = Setup(Equalizer.ready[1].gains, on: false), q = e2.player
            e2.load(startAt: 5.4) { s.url() }
            pump(8) { q.status == .ended }
            e2.on = true; q.reroute(); q.play()
            pump(8) { q.equalized && q.position > 0.2 }
            check(q.equalized && q.position < 2, "eq route: turned on after the end, Play starts anew through it (\(q.position))")
            q.stop()
            let e3 = Setup(Equalizer.ready[1].gains, on: false), r = e3.player
            e3.load(startAt: 5) { s.url() }
            pump(8) { r.position > r.duration - 0.35 && r.duration > 0 }
            e3.on = true; r.reroute()
            pump(8) { r.status == .ended }
            check(r.status == .ended, "eq route: turned on at the very end, the track still ends (\(r.status) at \(r.position) of \(r.duration))")
            r.stop()
        }
        do {                                            // a local file and a list no file can be made of
            let e = Setup(Equalizer.ready[1].gains), p = e.player, wav = toneFile(seconds: 3, name: "eq")
            defer { try? FileManager.default.removeItem(at: wav) }
            e.load { wav }
            pump(6) { p.position > 0.3 }
            check(p.equalized && near(e.change(), 20 * log10(pow(10, (Equalizer.lift(Equalizer.solve(Equalizer.ready[1].gains), at: 440) - 5.13) / 20)), 0.3), "eq route: a plain file")
            var told = 0
            p.onRoute = { told += 1 }
            e.load { s.url("odd") }
            pump(8) { p.position > 0.3 }
            check(p.position > 0.3 && p.beyondEqualizer && !p.equalized && told > 0, "eq route: a stream it cannot touch plays as it is (\(p.status))")
            e.load { s.url() }
            pump(8) { p.position > 0.3 }
            check(p.equalized && !p.beyondEqualizer, "eq route: the next one goes through it again")
            p.stop()
        }
    }

    @MainActor private static func troubleCheck(_ s: PretendStream) {
        do {                                            // the address expires while the song plays
            let e = Setup(Equalizer.ready[1].gains), p = e.player
            e.load { s.url("long") }
            pump(8) { p.position > 0.3 }
            s.key = "b"
            p.seek(to: 300)
            pump(12) { p.position > 300.3 && p.status == .playing }
            check(p.position > 300.3 && p.position < 303 && e.asked == 2 && p.equalized, "eq trouble: an expired address is asked for anew (\(p.status) at \(p.position), asked \(e.asked))")
            // no connection for two seconds
            s.down = true
            p.seek(to: 120)
            var stood = true
            pump(2) { stood = stood && p.position == 120; return false }
            check(stood, "eq trouble: no connection: the place that was chosen is shown, not the old one (\(p.position))")
            s.down = false
            let t = Date()
            pump(15) { p.position > 120.3 && p.status == .playing }
            check(p.position > 120.3 && p.position < 123 && p.equalized, "eq trouble: the connection is back, the song goes on (\(p.status) at \(p.position) after \(Date().timeIntervalSince(t)) s)")
            p.stop()
        }
        do {                                            // never a connection: said, not waited for ever
            s.down = true
            let e = Setup(Equalizer.ready[1].gains), p = e.player
            e.load { s.url() }
            pump(20) { if case .failed = p.status { return true }; return false }
            if case .failed = p.status { check(true, "") } else { check(false, "eq trouble: without a connection the track fails (\(p.status))") }
            s.down = false
        }
        do {                                            // AVPlayer does not take the file: the track plays without the equalizer
            let start = s.made.start
            let files = OneFile(fetch: { u, done in
                guard u.lastPathComponent == "start.mp4" else { OneFile.net(u, done); return }
                var d = [UInt8](start)
                if let b = SongFile.find(d, ["moov", "trak", "mdia", "minf", "stbl", "stsd"]) { for i in b.from + 8 + 36..<b.to { d[i] = 0xFF } }
                done(.success(Data(d)))
            })
            let e = Setup(Equalizer.ready[1].gains, files: files), p = e.player
            e.load { s.url() }
            pump(15) { p.position > 0.3 }
            check(p.position > 0.3 && p.beyondEqualizer && !p.equalized, "eq trouble: a file that does not open: the track plays as it is (\(p.status), asked \(e.asked))")
            p.stop()
        }
    }

    // MARK: In the app: transitions, the next track, the switch

    @MainActor private static func playbackCheck(_ s: PretendStream) {
        let kinds = [1: "song", 2: "song", 3: "odd", 4: "song"]
        var seconds = 1.0
        let nb = NativePlayback(policy: RetryPolicy(delays: [0.05, 0.1, 0.2], stallTimeout: 4), resolve: { t in StreamSource(url: s.url(kinds[t.id] ?? "song"), preview: false) }, report: { _ in }, hasOutput: { true }, crossfade: { seconds }, prepareLead: 3)
        let bridge = NowPlayingBridge()
        bridge.useNative(nb)
        nb.setVolume(0)
        let eq = bridge.equalizer, list = (1...4).map { track("Pop", id: $0) }
        eq.change { $0.choose("bass") }
        nb.start(list[0], in: list, shuffle: false)
        pump(8) { nb.state.position > 0.3 }
        check(nb.equalized && !eq.beyond, "eq app: the first track goes through it")
        nb.seek(toFraction: 0.45)
        pump(10) { nb.crossfading }
        check(nb.crossfading && nb.state.trackURL == list[1].permalinkURL && nb.equalized && nb.otherEqualizedForTests, "eq app: both sides of a transition go through it")
        pump(6) { !nb.crossfading }
        nb.next()
        pump(8) { nb.state.position > 0.3 }
        check(eq.beyond && !nb.equalized && nb.state.playing, "eq app: the panel is told about a track it cannot touch")
        nb.next()
        pump(8) { nb.state.position > 0.3 && nb.equalized }
        check(!eq.beyond && nb.equalized, "eq app: and about the next one it can")
        eq.change { $0.on = false }
        seconds = 0
        nb.start(list[0], in: list, shuffle: false)
        pump(8) { nb.state.position > 0.6 }
        let at = nb.state.position
        check(!nb.equalized && !eq.beyond, "eq app: off, a new track goes the old way")
        eq.change { $0.on = true }
        pump(8) { nb.equalized && nb.state.position > at + 0.3 }
        check(nb.equalized && nb.state.playing && nb.state.position > at && nb.state.trackURL == list[0].permalinkURL, "eq app: the switch turns it on in the middle of a track (\(nb.state.position))")
        nb.deactivate()
        eq.change { $0.on = false }; eq.change { $0.on = true }
        check(!nb.active, "eq app: the switch starts no music")
    }
}
