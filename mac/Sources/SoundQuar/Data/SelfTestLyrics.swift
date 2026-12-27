import Foundation

/// The words of songs (0.15.0) on a pretend LRCLIB: the right recording is found, a wrong one never is, and nothing is asked before a yes.
extension SelfTest {
    @MainActor static func lyricsCheck() {
        lyricsTableCheck()
        lyricsClientCheck()
        lyricsModelCheck()
        nowCheck()
    }

    /// scripts/lyrics-cases.json, the table both versions share (`scripts/selftest.sh` says where it is).
    private static func lyricsTableCheck() {
        guard let path = ProcessInfo.processInfo.environment["SQ_LYRICS_CASES"] else { print("NOTE: no SQ_LYRICS_CASES, the table of lyrics examples was not checked"); return }
        guard let d = FileManager.default.contents(atPath: path), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let asks = j["asks"] as? [[String: Any]], let same = j["same"] as? [[String: Any]], let lrc = j["lrc"] as? [[String: Any]], let loose = j["loose"] as? [[String: Any]]
        else { check(false, "lyrics table: cannot be read"); return }
        check(asks.count > 15 && same.count > 15 && lrc.count > 6 && loose.count > 2, "lyrics table: it is whole")
        func text(_ c: [String: Any], _ k: String) -> String { c[k] as? String ?? "" }
        for c in asks {
            let got = LyricRules.asks(title: text(c, "title"), user: text(c, "user"), credit: c["credit"] as? String).map { [$0.title, $0.artist] }
            check(got == c["want"] as? [[String]], "lyrics: what is asked for \"\(text(c, "title"))\" of \(text(c, "user")): \(got)")
        }
        for c in same {
            let r = c["record"] as! [Any], credit = c["credit"] as? String, dur = (c["duration"] as! NSNumber).doubleValue
            let rec = LyricRecord(title: r[0] as! String, artist: r[1] as! String, duration: (r[2] as! NSNumber).doubleValue)
            let got = LyricRules.asks(title: text(c, "title"), user: text(c, "user"), credit: credit)
                .contains { LyricRules.same(rec, $0, title: text(c, "title"), user: text(c, "user"), credit: credit, duration: dur) }
            check(got == c["want"] as? Bool, "lyrics: the same recording? \(text(c, "why")): \(got)")
        }
        for c in lrc {
            let got = LyricRules.lrc(text(c, "text"), duration: (c["duration"] as! NSNumber).doubleValue)
            let want = (c["want"] as! [[Any]]).map { LyricLine(t: ($0[0] as! NSNumber).doubleValue, text: $0[1] as! String, until: ($0[2] as? NSNumber)?.doubleValue) }
            check(got.count == want.count && zip(got, want).allSatisfy { abs($0.t - $1.t) < 0.001 && $0.text == $1.text && abs(($0.until ?? -1) - ($1.until ?? -1)) < 0.001 },
                  "lyrics: lines, \(text(c, "why")): \(got)")
        }
        for c in loose { check(LyricRules.loose(text(c, "text")) == c["want"] as? [String], "lyrics: words without seconds: \(text(c, "text"))") }
    }

    /// A base of a few records that can fail in every way the real one could.
    final class PretendBase: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [URLRequest] = []
        var requests: [URLRequest] { lock.withLock { list } }
        var get: Any?                                   // nil: 404
        var search: [Any] = []
        var refuse: [(Int, [String: String])] = []      // these answers come first
        var raw: Data?
        var down = false
        var slow = 0.0
        static func rec(_ title: String = "Paper Boats", _ artist: String = "Mira Vale", _ dur: Double = 200, synced: String? = nil, plain: String? = nil, instrumental: Bool = false) -> [String: Any] {
            ["id": 1, "trackName": title, "artistName": artist, "albumName": "x", "duration": dur, "instrumental": instrumental,
             "plainLyrics": plain as Any? ?? NSNull(), "syncedLyrics": synced as Any? ?? NSNull()]
        }
        var client: LyricsClient {
            LyricsClient(fetch: { [self] r in
                let code: (Int, [String: String])? = lock.withLock { list.append(r); return refuse.isEmpty ? nil : refuse.removeFirst() }
                if slow > 0 { try await Task.sleep(nanoseconds: UInt64(slow * 1e9)) }
                if down { throw URLError(.notConnectedToInternet) }
                func answer(_ c: Int, _ d: Data, _ h: [String: String] = [:]) -> (Data, URLResponse) { (d, HTTPURLResponse(url: r.url!, statusCode: c, httpVersion: nil, headerFields: h)!) }
                if let code { return answer(code.0, Data("<html>busy</html>".utf8), code.1) }
                if let raw { return answer(200, raw) }
                if r.url!.path == "/api/get" {
                    guard let get else { return answer(404, Data(#"{"statusCode":404,"name":"TrackNotFound"}"#.utf8)) }
                    return answer(200, try JSONSerialization.data(withJSONObject: get))
                }
                return answer(200, try JSONSerialization.data(withJSONObject: search))
            }, pause: { _ in })
        }
    }
    private static let sung = "[00:10.00]one\n[00:14.00]two\n[00:19.00]three"
    private static let sungLines: Lyrics = .timed([LyricLine(t: 10, text: "one"), LyricLine(t: 14, text: "two"), LyricLine(t: 19, text: "three")])

    @MainActor private static func lyricsAnswer(_ b: PretendBase, title: String = "Paper Boats", user: String = "Mira Vale", credit: String? = nil, duration: Double = 200) -> Result<Lyrics?, Error> {
        var out: Result<Lyrics?, Error>?
        Task { @MainActor in do { out = .success(try await b.client.lyrics(title: title, user: user, credit: credit, duration: duration)) } catch { out = .failure(error) } }
        pump(6) { out != nil }
        return out ?? .failure(URLError(.timedOut))
    }

    @MainActor private static func lyricsClientCheck() {
        func words(_ r: Result<Lyrics?, Error>) -> Lyrics? { (try? r.get()) ?? nil }
        func failed(_ r: Result<Lyrics?, Error>) -> LyricsClient.Failure? { if case .failure(let e) = r { return e as? LyricsClient.Failure }; return nil }

        let exact = PretendBase(); exact.get = PretendBase.rec(synced: sung, plain: "one\ntwo")
        check(words(lyricsAnswer(exact)) == sungLines && exact.requests.count == 1, "lyrics: the exact record at the first question")
        let r = exact.requests[0], q = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems!
        check(r.url!.scheme == "https" && r.url!.host == "lrclib.net" && r.url!.path == "/api/get", "lyrics: asked at lrclib.net over https")
        check(q.map(\.name) == ["track_name", "artist_name", "duration"] && q.map(\.value) == ["Paper Boats", "Mira Vale", "200"], "lyrics: only the title, the artist and the length are sent: \(q)")
        let agent = r.value(forHTTPHeaderField: "User-Agent") ?? ""
        check(agent.hasPrefix("SoundQuar v") && agent.hasSuffix(" (https://github.com/playciber14-maker/soundquar)") && !agent.contains("@"), "lyrics: the program names itself, no mail address: \(agent)")
        check(r.value(forHTTPHeaderField: "Cookie") == nil && r.value(forHTTPHeaderField: "Authorization") == nil, "lyrics: nothing of the account goes along")
        check(LyricsClient.request("/x", [("a", "1+1 & more=yes")]).url!.absoluteString == "https://lrclib.net/x?a=1%2B1%20%26%20more%3Dyes", "lyrics: signs in a title are written safely")

        let found = PretendBase(); found.search = [PretendBase.rec(dur(240)), PretendBase.rec(synced: sung), "junk", ["trackName": 5]]
        check(words(lyricsAnswer(found)) == sungLines && found.requests.map(\.url!.path) == ["/api/get", "/api/search"], "lyrics: no exact one: found by search, garbage in the list is skipped")
        let far = PretendBase(); far.search = [PretendBase.rec("Paper Boats", "Mira Vale", 240, synced: sung)]
        check((try? lyricsAnswer(far).get()) == .some(nil), "lyrics: another length is another recording: no words")
        let remix = PretendBase(); remix.search = [PretendBase.rec("Paper Boats (Otto Remix)", synced: sung)]
        check((try? lyricsAnswer(remix).get()) == .some(nil), "lyrics: a remix's words are not shown at the song")
        let plain = PretendBase(); plain.get = PretendBase.rec(plain: "one\ntwo"); plain.search = [PretendBase.rec(synced: sung)]
        check(words(lyricsAnswer(plain)) == sungLines, "lyrics: a record with seconds is looked for when the first has only words")
        let only = PretendBase(); only.get = PretendBase.rec(plain: "one\ntwo")
        check(words(lyricsAnswer(only)) == .loose(["one", "two"]), "lyrics: only words: shown without seconds")
        let quiet = PretendBase(); quiet.get = PretendBase.rec(instrumental: true)
        check((try? lyricsAnswer(quiet).get()) == .some(nil) && quiet.requests.count == 1, "lyrics: an instrumental: known at once, no more questions")
        let empty = PretendBase()
        check((try? lyricsAnswer(empty).get()) == .some(nil) && empty.requests.count == 3, "lyrics: nothing there: three questions, then none (\(empty.requests.count))")
        let dash = PretendBase()
        check((try? lyricsAnswer(dash, title: "Mira Vale - Paper Boats", user: "someone").get()) == .some(nil) && dash.requests.count == 5, "lyrics: at most five questions about one track (\(dash.requests.count))")
        for (name, d) in [("not JSON", "<html>"), ("empty", ""), ("half", "{\"trackName\":")] {
            let b = PretendBase(); b.raw = Data(d.utf8)
            check(failed(lyricsAnswer(b)) == .closed, "lyrics: garbage instead of an answer (\(name)): given up quietly")
        }
        let odd = PretendBase(); odd.raw = Data(#"{"trackName":null,"syncedLyrics":7}"#.utf8)
        check((try? lyricsAnswer(odd).get()) == .some(nil), "lyrics: an answer of another shape is no words")
        let down = PretendBase(); down.down = true
        if case .failure = lyricsAnswer(down) { check(down.requests.count == 1, "lyrics: no network: one try") } else { check(false, "lyrics: no network must be an error, not \"no words\"") }
        let busy = PretendBase(); busy.refuse = [(429, ["Retry-After": "7"])]
        check(failed(lyricsAnswer(busy)) == .busy(7) && busy.requests.count == 1, "lyrics: 429: stops at once and says how long to wait")
        let over = PretendBase(); over.refuse = [(503, [:])]
        check(failed(lyricsAnswer(over)) == .busy(5), "lyrics: 503 without a time: five seconds")
        let wild = PretendBase(); wild.refuse = [(429, ["Retry-After": "99999999"])]
        check(failed(lyricsAnswer(wild)) == .busy(600), "lyrics: an absurd wait is cut")
        let long = PretendBase()
        check((try? lyricsAnswer(long, duration: 4000).get()) == .some(nil) && long.requests.isEmpty, "lyrics: a mix longer than an hour is not asked about")
        func dur(_ d: Double) -> String { "Paper Boats " + String(Int(d)) }
    }

    @MainActor private static func lyricsModelCheck() {
        var choice: Bool?, clock = 1000.0
        func model(_ b: PretendBase) -> LyricsModel { LyricsModel(client: b.client, load: { choice }, save: { choice = $0 }, now: { clock }) }
        func song(_ id: Int, _ title: String = "Paper Boats", duration: Double = 200, piece: Bool = false) -> LyricsModel.Song { .init(id: id, title: title, user: "Mira Vale", credit: nil, duration: duration, piece: piece) }
        func rest(_ s: Double = 0.15) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

        let b = PretendBase(); b.get = PretendBase.rec(synced: sung)
        let m = model(b)
        check(m.state == .off, "lyrics: nothing before the screen opens")
        m.show(song(1)); rest()
        check(m.state == .undecided && b.requests.isEmpty, "lyrics: before the answer nothing is sent, only the question is shown")
        m.show(song(2)); rest()
        check(m.state == .undecided && b.requests.isEmpty, "lyrics: nor for the next track")
        m.show(song(3, piece: true)); rest()
        check(m.state == .none && b.requests.isEmpty, "lyrics: a 30-second piece asks nothing, not even the question")
        m.show(song(2))
        m.decide(false); rest()
        check(m.state == .off && choice == false && b.requests.isEmpty, "lyrics: \"Не надо\": remembered, nothing sent")
        m.show(nil); m.show(song(4)); rest()
        check(m.state == .off && b.requests.isEmpty, "lyrics: and never asked again")
        m.decide(true); pump(3) { m.state == .ready(sungLines) }
        check(m.state == .ready(sungLines) && choice == true && b.requests.count == 1, "lyrics: turned on: the playing track is looked up at once (\(m.state))")
        m.show(nil); rest(); m.show(song(4)); rest()
        check(m.state == .ready(sungLines) && b.requests.count == 1, "lyrics: known words are not asked for again")
        m.show(song(5, piece: true)); rest()
        check(m.state == .none && b.requests.count == 1, "lyrics: a 30-second piece has no words in place")
        m.show(nil); rest()
        check(b.requests.count == 1, "lyrics: with the screen closed nothing is asked")

        // the answer about the track before must not come to the one that plays now
        let s = PretendBase(); s.get = PretendBase.rec(synced: sung); s.slow = 0.12
        let m2 = model(s)
        m2.show(song(1)); pump(2) { s.requests.count == 1 }
        s.get = nil
        m2.show(song(2, "Other Song")); pump(3) { m2.state == .none }; rest(0.3)
        check(m2.state == .none, "lyrics: a late answer about the track before is thrown away (\(m2.state))")

        // several times "Next": one question, about the last
        var gate: [CheckedContinuation<Void, Never>] = []
        let n = PretendBase(); n.get = PretendBase.rec("Song 9", synced: sung)
        var c = n.client; c.pause = { _ in await withCheckedContinuation { k in DispatchQueue.main.async { gate.append(k) } } }
        let m3 = LyricsModel(client: c, load: { true }, save: { _ in }, now: { clock })
        for i in 1...9 { m3.show(song(i, "Song \(i)")); rest(0.02) }
        check(m3.state == .looking && n.requests.isEmpty, "lyrics: the first half a second nothing is sent")
        gate.forEach { $0.resume() }; pump(3) { m3.state == .ready(sungLines) }
        check(n.requests.count == 1 && n.requests[0].url!.query!.contains("Song%209"), "lyrics: \"Next\" nine times: only the last track is asked about (\(n.requests.count))")

        // 429: waits as long as it was told, then once more
        let w = PretendBase(); w.get = PretendBase.rec(synced: sung); w.refuse = [(429, ["Retry-After": "7"])]
        var waits: [Double] = []
        var cw = w.client; cw.pause = { d in await MainActor.run { waits.append(d); clock += d } }
        let m4 = LyricsModel(client: cw, load: { true }, save: { _ in }, now: { clock })
        m4.show(song(1)); pump(3) { m4.state == .ready(sungLines) }
        check(m4.state == .ready(sungLines) && w.requests.count == 2 && waits.contains { $0 >= 7 && $0 <= 9.2 }, "lyrics: 429: waits the time the base says, then asks once more (\(waits))")
        let e = PretendBase(); e.refuse = Array(repeating: (429, ["Retry-After": "3"]), count: 20)
        var ce = e.client; ce.pause = { d in await MainActor.run { clock += d } }
        let m5 = LyricsModel(client: ce, load: { true }, save: { _ in }, now: { clock })
        m5.show(song(1)); pump(3) { m5.state == .none && e.requests.count >= 3 }; rest()
        check(m5.state == .none && e.requests.count == 3, "lyrics: a base that stays busy is left alone after three tries (\(e.requests.count))")

        // no network: quietly nothing, and the next opening asks again
        let d = PretendBase(); d.down = true
        let m6 = LyricsModel(client: d.client, load: { true }, save: { _ in }, now: { clock })
        m6.show(song(1)); pump(3) { m6.state == .none }
        d.down = false; d.get = PretendBase.rec(synced: sung)
        m6.show(nil); m6.show(song(1)); pump(3) { m6.state == .ready(sungLines) }
        check(m6.state == .ready(sungLines), "lyrics: no network the first time: found at the next opening")
    }
}
