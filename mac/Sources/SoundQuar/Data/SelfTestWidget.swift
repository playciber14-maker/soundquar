import AppKit
import WebKit

/// Checks of the tracks SoundCloud's own embedded player has to play (WidgetPage): with a made-up player that keeps real time,
/// and the page itself with a small Widget API of its own. No internet, no sound.
extension SelfTest {
    /// A made-up embedded player for one track.
    @MainActor private final class Pretend: WidgetTrack {
        var onEvent: ((WidgetEvent) -> Void)?
        let id: Int
        var orders: [String] = []
        var seconds = 60.0, at = 0.0, sounds = false, closed = false, volume = -1.0
        var tellsEnd = false, silent = false, deaf = 0, frozen = false, asked = 0, losesJumps = 0, loud: [Int] = []
        private var timer: Timer?
        init(_ id: Int) { self.id = id }
        func ready(after s: Double = 0.05) { DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { self.tell(.ready(self.seconds)) } } }
        func tell(_ e: WidgetEvent) { if !closed { onEvent?(e) } }
        func play() {
            orders.append("play")
            if deaf > 0 { deaf -= 1; return }
            start()
        }
        func start() {
            guard !silent else { tell(.playing(at)); return }        // says it plays, but nothing is heard
            sounds = true
            tell(.playing(at))
            timer?.invalidate()
            var n = 0
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                MainActor.assumeIsolated {
                    guard self.sounds, !self.frozen else { return }
                    self.at = min(self.seconds, self.at + 0.05); n += 1
                    if self.volume > 0, self.loud.last != Int(self.at) { self.loud.append(Int(self.at)) }
                    if n % 4 == 0 { self.tell(.at(self.at)) }
                    if self.at >= self.seconds, self.tellsEnd { self.halt(); self.tell(.ended(self.seconds)) }
                }
            }
        }
        func halt() { sounds = false; timer?.invalidate(); tell(.paused(at)) }
        func pause() { orders.append("pause"); if deaf > 0 { deaf -= 1; return }; halt() }
        func seek(to s: Double) {
            orders.append("seek \(Int(s.rounded()))")
            if losesJumps > 0 { losesJumps -= 1; tell(.at(s)); return }       // says it is there, and is not
            at = s
        }
        func setVolume(_ v: Double) { volume = v; orders.append("volume \(Int((v * 100).rounded()))") }
        func ask() { asked += 1; if !frozen { tell(.at(at)) } }
        func close() { closed = true; sounds = false; timer?.invalidate(); onEvent = nil }
    }

    @MainActor static func widgetCheck() {
        widgetRules()
        widgetPlayer()
        widgetTrouble()
        widgetQueue()
        widgetPage()
    }

    // MARK: Which tracks

    private static func widgetRules() {
        check(WidgetAddress.track(WidgetAddress.url(2420603220)) == 2420603220, "widget: the address keeps the track")
        check(WidgetAddress.track(URL(string: "https://soundcloud.com/a/b")!) == nil && WidgetAddress.track(URL(fileURLWithPath: "/tmp/1")) == nil, "widget: other addresses are not taken for one")
        func t(_ proto: String, _ mime: String = "audio/mp4", snipped: Bool = false) -> Transcoding { Transcoding(url: "u", preset: "aac_160k", proto: proto, mime: mime, snipped: snipped) }
        let locked = [t("cbc-encrypted-hls"), t("ctr-encrypted-hls")]
        check(StreamPick.needsWidget(locked) && StreamPick.needsWidget(locked + [t("hls", "audio/ogg")]), "widget: a track with encrypted formats only")
        check(!StreamPick.needsWidget(locked + [t("hls")]) && !StreamPick.needsWidget([t("progressive", "audio/mpeg")]), "widget: a format AVPlayer plays comes first")
        check(!StreamPick.needsWidget(locked + [t("hls", snipped: true)]), "widget: a Go+ track plays its preview as before")
        check(!StreamPick.needsWidget([]), "widget: a track without any sound is not for it")
        func json(_ proto: String) -> [String: Any] {
            ["id": 5, "title": "x", "media": ["transcodings": [["url": "u", "preset": "aac_160k", "snipped": false, "format": ["protocol": proto, "mime_type": "audio/mp4"]]]]]
        }
        check(Track(json: json("cbc-encrypted-hls"))?.locked == true && Track(json: json("hls"))?.locked == nil && track(nil).locked == nil, "widget: a track knows it from the list")
        if let t = Track(json: json("ctr-encrypted-hls")), let d = try? JSONEncoder().encode(t), let plain = try? JSONEncoder().encode(track(nil)) {
            check((try? JSONDecoder().decode(Track.self, from: d))?.locked == true, "widget: kept in the cache")
            check(!String(decoding: plain, as: UTF8.self).contains("locked") && (try? JSONDecoder().decode(Track.self, from: plain)) != nil, "widget: a track saved by an older version is still read")
        } else { check(false, "widget: a track is saved") }
        check(StreamError.refused.isPermanent && PlayFailure.reason(StreamError.refused) == "трек защищён, SoundCloud не дал его сыграть", "widget: a refusal in words")
    }

    // MARK: One track

    @MainActor private static func player(_ policy: RetryPolicy = RetryPolicy(delays: [0.01, 0.01, 0.01]), _ made: @escaping @MainActor (Pretend, Int) -> Void = { p, _ in p.ready() }) -> (NativePlayer, () -> [Pretend]) {
        let p = NativePlayer(policy: policy)
        final class Box { var all: [Pretend] = [] }
        let box = Box()
        p.widgets = { id in let w = Pretend(id); box.all.append(w); made(w, box.all.count); return w }
        p.setVolume(0.3)
        return (p, { box.all })
    }

    @MainActor private static func widgetPlayer() {
        let here = WidgetAddress.url(7)
        do {
            let (p, all) = player()
            var said: [NativePlayer.Status] = []
            p.onEvent = { if said.last != $0.status { said.append($0.status) } }
            p.load { here }
            pump(3) { p.status == .playing }
            guard let w = all().first else { check(false, "widget: opened"); return }
            check(w.id == 7 && all().count == 1 && p.embedded, "widget: the track is opened there once")
            check(w.orders.firstIndex(of: "volume 30").map { $0 < (w.orders.firstIndex(of: "play") ?? 0) } == true, "widget: the volume comes before the sound (\(w.orders))")
            check(said == [.loading, .playing] && p.duration == 60 && p.beyondEqualizer && !p.equalized, "widget: loading until it is heard (\(said), \(p.duration))")
            pump(1.2) { false }
            check(abs(p.position - w.at) < 0.7 && p.position > 0.8, "widget: its time runs in the bar (\(p.position), \(w.at))")
            check(abs(p.currentSeconds - w.at) < 0.4 && p.isRunning, "widget: and between the news (\(p.currentSeconds), \(w.at))")
            p.setVolume(0.8); p.setGain(0.5)
            check(abs(w.volume - 0.4) < 0.001 && abs(p.outputLevel - 0.4) < 0.001, "widget: the volume and the fade reach it (\(w.volume))")
            p.pause()
            let at = p.position
            check(p.status == .paused && !w.sounds && w.orders.last == "pause", "widget: pause (\(p.status))")
            pump(0.8) { false }
            check(p.position == at && p.status == .paused, "widget: stays where it is")
            p.play()
            check(p.status == .playing && w.sounds, "widget: goes on")
            // a jump, and news from before it that come late
            p.seek(to: 40)
            w.tell(.at(2.2))
            check(p.position == 40 && w.orders.contains("seek 40"), "widget: a jump; older news do not move it back (\(p.position))")
            pump(1) { false }
            check(p.position > 40.3 && p.position < 42, "widget: goes on from there (\(p.position))")
            // the end: known here, the widget itself says nothing
            p.seek(to: 59)
            let t = Date()
            pump(4) { p.status == .ended }
            check(p.status == .ended && Date().timeIntervalSince(t) < 1.7 && p.position == 60, "widget: the end is noticed in time (\(p.status), \(Date().timeIntervalSince(t)))")
            check(w.orders.suffix(2) == ["pause", "seek 0"] && !w.sounds, "widget: and it waits at the start (\(w.orders.suffix(2)))")
            p.play()
            w.tell(.at(59.9)); w.tell(.ended(60))
            check(p.status == .playing && p.position < 1, "widget: plays again from the start; the old end does not end it (\(p.status), \(p.position))")
            pump(1.2) { false }
            check(p.status == .playing && p.position > 0.6 && p.position < 2.5 && all().count == 1, "widget: and goes on (\(p.status), \(p.position))")
            p.stop()
            check(w.closed && !p.embedded && p.status == .idle, "widget: stop closes it")
        }
        // it tells the end itself; an end in the middle is none
        do {
            let (p, all) = player { w, _ in w.seconds = 1.2; w.tellsEnd = true; w.ready() }
            p.load { here }
            pump(4) { p.status == .ended }
            check(p.status == .ended && all().count == 1, "widget: a short track ends once (\(p.status))")
            p.stop()
            let (q, more) = player()
            q.load { here }
            pump(3) { q.position > 0.4 }
            more().first?.tell(.ended(3))
            check(q.status == .loading, "widget: an end in the middle: opened again (\(q.status))")
            pump(3) { q.status == .playing }
            check(more().count == 2 && more().first?.closed == true && more().last?.orders.contains { $0.hasPrefix("seek") } == true, "widget: from the same place (\(more().map(\.orders)))")
            q.stop()
        }
        // paused before it is there, and while it starts
        do {
            let (p, all) = player { w, _ in w.ready(after: 0.3) }
            p.load { here }
            pump(1) { !all().isEmpty }
            p.pause()
            pump(1) { p.status == .paused }
            check(p.status == .paused && all().first?.orders.contains("play") == false, "widget: paused while it opens: it does not start (\(all().first?.orders ?? []))")
            p.play()
            pump(2) { p.status == .playing }
            check(p.status == .playing, "widget: and starts on Play (\(p.status))")
            p.stop()
            let (q, more) = player { w, _ in w.silent = true; w.ready() }
            q.load { here }
            pump(2) { more().first?.orders.contains("play") == true }
            pump(0.2) { false }
            check(q.status == .loading, "widget: it says \"playing\" before there is sound: still loading (\(q.status))")
            q.pause()
            check(q.status == .paused && more().first?.orders.last == "pause", "widget: paused while it starts (\(q.status))")
            q.stop()
            let (r, third) = player()
            r.load(startAt: 25, autoplay: false) { here }
            pump(2) { r.status == .paused }
            check(r.position == 25 && third().first?.orders.filter { !$0.hasPrefix("vol") } == ["seek 25"], "widget: opened in advance, at its place, silent (\(third().first?.orders ?? []))")
            r.stop()
        }
        // the jump before the first sound gets lost: given again, and the wrong place is not heard
        for lost in [0, 1, 2] {
            let (p, all) = player { w, _ in w.losesJumps = lost; w.ready() }
            p.load(startAt: 25) { here }
            pump(6) { p.status == .playing }
            pump(0.5) { false }
            check(p.status == .playing && p.position > 25.2 && p.position < 28, "widget: starts in the middle, \(lost) jumps lost (\(p.status), \(p.position))")
            check(all().first?.loud.isEmpty == false && all().first?.loud.allSatisfy { $0 >= 25 } == true && all().first?.volume == 0.3, "widget: only the right place is heard (\(all().first?.loud ?? []), \(all().first?.volume ?? -1))")
            p.stop()
        }
        // it does not go there at all: the app follows it, with sound
        do {
            let (p, all) = player { w, _ in w.losesJumps = 99; w.ready() }
            p.load(startAt: 25) { here }
            pump(8) { p.status == .playing }
            check(p.status == .playing && p.position < 10 && all().first?.volume == 0.3 && all().first?.orders.filter { $0 == "seek 25" }.count == 4, "widget: jumps never taken: plays from where it is (\(p.status), \(p.position))")
            p.stop()
        }
    }

    // MARK: Trouble

    @MainActor private static func widgetTrouble() {
        let here = WidgetAddress.url(7)
        func why(_ p: NativePlayer) -> String? { if case .failed(let s) = p.status { return s }; return nil }
        do {
            let (p, all) = player { w, _ in DispatchQueue.main.async { MainActor.assumeIsolated { w.tell(.refused) } } }
            p.load { here }
            pump(3) { why(p) != nil }
            check(why(p) == "трек защищён, SoundCloud не дал его сыграть" && all().count == 1 && all()[0].closed, "widget: refused: one try, then the reason (\(p.status), \(all().count))")
            let (q, more) = player { w, _ in DispatchQueue.main.async { MainActor.assumeIsolated { w.tell(.lost) } } }
            q.load { here }
            pump(3) { why(q) != nil }
            check(why(q) == "плеер SoundCloud не открылся" && more().count == 4 && more().allSatisfy(\.closed), "widget: does not open: the usual tries (\(q.status), \(more().count))")
        }
        do {
            let (p, all) = player(RetryPolicy(delays: [0.01], openTimeout: 0.2)) { _, _ in }
            p.load { here }
            pump(3) { why(p) != nil }
            check(why(p) != nil && all().count == 2 && all().allSatisfy(\.closed), "widget: never answers: given up (\(p.status), \(all().count))")
            let (q, more) = player(RetryPolicy(delays: [0.01], startTimeout: 0.8)) { w, _ in w.silent = true; w.ready() }
            q.load { here }
            pump(3) { why(q) != nil }
            check(why(q)?.contains("не начал") == true && more().allSatisfy(\.closed), "widget: never sounds: given up (\(q.status))")
        }
        // the page is gone in the middle
        do {
            let (p, all) = player { w, n in w.losesJumps = n == 2 ? 1 : 0; w.ready() }
            p.load(startAt: 20) { here }
            pump(3) { p.position > 20.6 }
            let at = p.position
            all().first?.tell(.lost)
            pump(3) { p.status == .playing }
            check(p.status == .playing && all().count == 2 && p.position >= at - 0.1, "widget: gone in the middle: opened again there (\(p.position), \(at))")
            pump(0.4) { false }
            check(all().last?.loud.isEmpty == false && all().last?.loud.allSatisfy { $0 >= 20 } == true, "widget: and only that place is heard (\(all().last?.loud ?? []))")
            // another track: what the old one says no longer counts
            let old = all().last, ear = old?.onEvent
            p.load { WidgetAddress.url(8) }
            pump(3) { p.status == .playing }
            ear?(.ended(60)); ear?(.refused)
            check(p.status == .playing && all().last?.id == 8 && old?.closed == true, "widget: a track that was left is silent and not heard (\(p.status))")
            p.stop()
        }
        // an order that got lost is given again; a key pressed elsewhere is followed
        do {
            let (p, all) = player()
            p.load { here }
            pump(3) { p.status == .playing }
            guard let w = all().first else { check(false, "widget: opened"); return }
            w.deaf = 1
            p.pause()
            w.tell(.playing(w.at))
            check(w.sounds && p.status == .paused, "widget: it did not hear the pause")
            pump(1) { !w.sounds }
            check(!w.sounds && p.status == .paused && w.orders.filter { $0 == "pause" }.count == 2, "widget: told again (\(w.orders.suffix(3)))")
            pump(3.1) { false }
            w.start()
            pump(1) { p.status == .playing }
            check(p.status == .playing && w.sounds, "widget: started by a media key: the app follows (\(p.status))")
            w.halt()
            pump(1) { p.status == .paused }
            check(p.status == .paused && !w.sounds, "widget: paused by a media key: the app follows (\(p.status))")
            p.stop()
        }
        // no news: it is asked, then the track counts as stuck and is opened again
        do {
            let (p, all) = player(RetryPolicy(delays: [0.01], stallTimeout: 0.6))
            p.load { here }
            pump(3) { p.position > 0.5 }
            all().first?.frozen = true
            pump(2) { (all().first?.asked ?? 0) > 0 }
            check((all().first?.asked ?? 0) > 0 && p.status == .playing, "widget: no news: it is asked (\(all().first?.asked ?? 0))")
            pump(6) { p.status == .buffering }
            check(p.status == .buffering, "widget: stuck (\(p.status))")
            pump(3) { p.status == .playing }
            check(p.status == .playing && all().count == 2, "widget: opened again (\(p.status), \(all().count))")
            p.stop()
        }
        // the internet was away for a moment: it goes on by itself, nothing is opened again
        do {
            let (p, all) = player()
            p.load { here }
            pump(3) { p.position > 0.5 }
            all().first?.frozen = true
            pump(6) { p.status == .buffering }
            let at = p.position
            all().first?.frozen = false
            pump(2) { p.status == .playing }
            check(p.status == .playing && all().count == 1 && p.position < at + 1, "widget: goes on when the news come again (\(p.status), \(all().count))")
            p.stop()
        }
    }

    // MARK: In the queue

    @MainActor private static func widgetQueue() {
        let quiet = toneFile(seconds: 2.5, name: "wi-quiet", amplitude: 0)
        defer { try? FileManager.default.removeItem(at: quiet) }
        func song(_ id: Int, locked: Bool) -> Track { var t = track(nil, id: id); t.locked = locked ? true : nil; return t }
        final class Box { var all: [Pretend] = []; var notices: [String] = []; var both = 0; var faded = 0 }
        func make(_ list: [Track], fade: Double = 0, refuse: Int? = nil, hold: @escaping () -> Bool = { false }) -> (NativePlayback, Box) {
            let box = Box()
            let pb = NativePlayback(policy: RetryPolicy(delays: [0.01]), resolve: { t in StreamSource(url: t.locked == true ? WidgetAddress.url(t.id) : quiet) },
                                    report: { _ in }, hasOutput: { true }, crossfade: { fade }, prepareLead: 1.2, stopAtEnd: hold)
            pb.setWidgets { id in
                let w = Pretend(id); w.seconds = 2.5; box.all.append(w)
                if id == refuse { DispatchQueue.main.async { MainActor.assumeIsolated { w.tell(.refused) } } } else { w.ready() }
                return w
            }
            pb.setVolume(0.5)
            pb.onNotice = { box.notices.append($0) }
            return (pb, box)
        }
        func watch(_ pb: NativePlayback, _ box: Box, _ limit: Double, until done: () -> Bool) {
            pump(limit) {
                let p = pb.playersForTests, sounding = box.all.filter(\.sounds).count
                if p.current.running && p.other.running || sounding > 1 || sounding == 1 && !pb.embedded { box.both += 1 }
                if pb.crossfading { box.faded += 1 }
                return done()
            }
        }
        // ordinary, protected, protected, ordinary: one after another, never two at once, with and without the crossfade
        for fade in [0.0, 1.0] {
            let list = [song(1, locked: false), song(2, locked: true), song(3, locked: true), song(4, locked: false)]
            let (pb, box) = make(list, fade: fade)
            var titles: [String] = []
            pb.onState = { if titles.last != $0.title { titles.append($0.title) } }
            pb.start(list[0], in: list, shuffle: false)
            watch(pb, box, 5) { pb.preparedId == 2 }
            check(pb.preparedId == 2 && pb.state.title == "t1", "widget queue \(fade): the protected one is opened in time (\(pb.preparedId ?? 0))")
            watch(pb, box, 5) { pb.state.title == "t2" && pb.state.position > 0.2 }
            check(pb.embedded && pb.beyondEqualizer && box.all.count == 1 && box.all[0].id == 2, "widget queue \(fade): and then only started (\(box.all.map(\.id)))")
            watch(pb, box, 8) { pb.state.title == "t4" && pb.state.position > 0.2 }
            check(titles == ["t1", "t2", "t3", "t4"] && !pb.embedded && !pb.beyondEqualizer, "widget queue \(fade): goes through (\(titles))")
            check(box.both == 0 && box.faded == 0, "widget queue \(fade): never two at once, no transition (\(box.both), \(box.faded))")
            check(box.all.map(\.id) == [2, 3] && box.all.allSatisfy(\.closed) && box.all.allSatisfy { abs($0.volume - 0.5) < 0.001 }, "widget queue \(fade): each opened once, closed after (\(box.all.map(\.id)))")
            check(box.notices.isEmpty, "widget queue \(fade): nothing to say (\(box.notices))")
            pb.deactivate()
        }
        // Next near the end takes the prepared one at once; Previous and repeat; pause and volume through the whole player
        do {
            let list = [song(2, locked: true), song(3, locked: true)]
            let (pb, box) = make(list)
            pb.start(list[0], in: list, shuffle: false)
            watch(pb, box, 5) { pb.preparedId == 3 && box.all.count == 2 && box.all[1].orders.contains("volume 50") }
            pump(0.2) { false }
            pb.next()
            check(pb.state.title == "t3" && box.all.count == 2 && box.all[0].closed && box.all[1].orders.last == "play", "widget queue: Next takes the prepared one (\(box.all.map(\.orders)))")
            watch(pb, box, 3) { pb.state.position > 0.3 }
            pb.pause()
            check(!pb.state.playing && !box.all[1].sounds, "widget queue: pause")
            pb.play()
            check(pb.state.playing && box.all[1].sounds, "widget queue: play")
            pb.seek(toFraction: 0.5)
            check(box.all[1].orders.contains("seek 1"), "widget queue: a jump (\(box.all[1].orders))")
            pb.setRepeat(.one)
            watch(pb, box, 5) { pb.state.position > 1.5 }
            watch(pb, box, 5) { pb.state.position < 1 && pb.state.position > 0.2 }
            check(pb.state.title == "t3" && pb.state.playing && box.all.count == 2, "widget queue: repeat of one plays it again (\(pb.state.position), \(box.all.count))")
            pb.previous()
            watch(pb, box, 3) { pb.state.title == "t2" && pb.state.position > 0.2 }
            check(pb.state.title == "t2" && box.both == 0 && box.all.filter { !$0.closed }.count == 1, "widget queue: Previous (\(pb.state.title), \(box.both))")
            pb.deactivate()
            check(box.all.allSatisfy(\.closed), "widget queue: nothing left open")
        }
        // the sleep timer waits for the end of the track: the next one stays silent
        do {
            var hold = false
            let list = [song(2, locked: true), song(3, locked: true)]
            let (pb, box) = make(list, hold: { hold })
            pb.start(list[0], in: list, shuffle: false)
            watch(pb, box, 3) { pb.state.position > 0.3 }
            hold = true
            watch(pb, box, 5) { pb.state.title == "t3" }
            pump(0.6) { false }
            check(pb.state.title == "t3" && !pb.state.playing && !box.all.contains(where: \.sounds), "widget queue: silent after the end the sleep timer waited for")
            pb.deactivate()
        }
        // refused: the reason, then the next one
        do {
            let list = [song(2, locked: true), song(1, locked: false)]
            let (pb, box) = make(list, refuse: 2)
            pb.start(list[0], in: list, shuffle: false)
            watch(pb, box, 4) { pb.state.title == "t1" && pb.state.position > 0.1 }
            check(box.notices == ["Не удалось сыграть «t2»: трек защищён, SoundCloud не дал его сыграть. Включаю следующий."] && pb.state.title == "t1", "widget queue: refused: says why and goes on (\(box.notices))")
            pb.deactivate()
        }
    }

    // MARK: The page

    /// The part of the Widget API the page uses, without any sound.
    private static let api = """
    <script>window.SC = { Widget: function (f) {
      const on = {}, w = { orders: [], src: f.src, ms: 0, bind: (e, g) => { on[e] = g; }, tell: (e, d) => on[e] && on[e](d),
        getDuration: g => setTimeout(() => g(90000), 1), getPosition: g => setTimeout(() => g(w.ms), 1),
        play: () => { w.orders.push('play'); w.tell('p', { currentPosition: w.ms }); }, pause: () => { w.orders.push('pause'); w.tell('u', { currentPosition: w.ms }); },
        seekTo: ms => { w.orders.push('seek ' + ms); w.ms = ms; }, setVolume: v => w.orders.push('volume ' + v) };
      // orders given before it is ready reach nobody, as in the real one
      for (const n of ['play', 'pause', 'seekTo', 'setVolume']) { const real = w[n]; w[n] = x => { if (w.is) real(x); }; }
      (window.made = window.made || []).push(w); setTimeout(() => /tracks%2F13&/.test(f.src) ? w.tell('e') : (w.is = true, w.tell('r')), 30); return w; } };
    SC.Widget.Events = { READY: 'r', ERROR: 'e', PLAY: 'p', PAUSE: 'u', FINISH: 'f', PLAY_PROGRESS: 'g' };</script>
    """

    @MainActor private static func widgetPage() {
        func js(_ p: WidgetPage, _ code: String) -> String {
            var out: String?, done = false
            guard let web = p.web else { return "no page" }
            web.evaluateJavaScript("JSON.stringify(\(code))") { r, _ in out = r as? String; done = true }
            pump(3) { done }
            return out ?? "nothing"
        }
        let page = WidgetPage(api: api, player: "about:blank", patience: 0.4)
        var sounded = 0
        page.onSound = { sounded += 1 }
        check(page.web == nil, "widget page: made only when needed")
        let a = page.open(21)
        var said: [WidgetEvent] = []
        a.onEvent = { said.append($0) }
        a.setVolume(0.075)
        pump(5) { !said.isEmpty }
        check(said == [.ready(90)], "widget page: ready, with the length (\(said))")
        check(page.web?.window?.isVisible == false && page.web?.configuration.websiteDataStore.isPersistent == false, "widget page: in a window nobody sees, keeps nothing")
        a.seek(to: 12.5); a.play()
        pump(3) { said.count > 1 }
        check(said.last == .playing(12.5) && sounded == 1, "widget page: plays (\(said), \(sounded))")
        let orders = js(page, "made[0].orders")
        check(orders.hasPrefix("[\"volume 7.5\"") && orders.hasSuffix("\"seek 12500\",\"play\"]"), "widget page: the volume first, then the place, then the sound (\(orders))")
        let src = js(page, "made[0].src")
        check(src.contains("tracks%2F21&") && src.contains("auto_play=false"), "widget page: the right track, never by itself (\(src))")
        // many news at once are thinned out; asked, it answers at once
        said = []
        _ = js(page, "[...Array(20).keys()].map(i => made[0].tell('g', { currentPosition: 13000 + i })) && 1")
        pump(1) { !said.isEmpty }
        pump(0.2) { false }
        check(said == [.at(13)], "widget page: news are thinned out (\(said))")
        a.ask()
        pump(1) { said.count > 1 }
        check(said.last == .at(12.5), "widget page: answers when asked (\(said))")
        _ = js(page, "made[0].tell('f', { currentPosition: 90000 }) || 1")
        pump(1) { said.last == .ended(90) }
        check(said.last == .ended(90), "widget page: the end (\(said))")
        // a second one beside it; a refusal; what is closed is gone
        let b = page.open(13)
        var other: [WidgetEvent] = []
        b.onEvent = { other.append($0) }
        pump(3) { !other.isEmpty }
        check(other == [.refused], "widget page: a refusal (\(other))")
        check(js(page, "document.querySelectorAll('iframe').length") == "2", "widget page: two players on it")
        b.close()
        a.pause()
        pump(1) { said.last == .paused(12.5) }
        check(js(page, "document.querySelectorAll('iframe').length") == "1" && said.last == .paused(12.5), "widget page: a closed one is taken off, the other still hears (\(said.last.map { "\($0)" } ?? ""))")
        // the go-between's door
        check(page.web?.configuration.websiteDataStore.proxyConfigurations.isEmpty == true, "widget page: as any program")
        a.close()
        pump(0.1) { false }
        check(page.web != nil, "widget page: stays for a moment")
        pump(2) { page.web == nil }
        check(page.web == nil && page.count == 0, "widget page: then let go")
        WidgetPage.use(port: 4567)
        let c = page.open(22)
        var third: [WidgetEvent] = []
        c.onEvent = { third.append($0) }
        check(page.web?.configuration.websiteDataStore.proxyConfigurations.count == 1, "widget page: through the go-between when the help is on")
        WidgetPage.use(port: nil)
        pump(5) { !third.isEmpty }
        check(third == [.ready(90)], "widget page: opens again after it was let go (\(third))")
        c.close()
        // no Widget API (no internet): lost, and the next try starts afresh
        let none = WidgetPage(api: "", player: "about:blank", patience: 0.4), d = none.open(1)
        var fourth: [WidgetEvent] = []
        d.onEvent = { fourth.append($0) }
        pump(5) { !fourth.isEmpty }
        check(fourth == [.lost] && none.web == nil, "widget page: without the API it is lost (\(fourth))")
        d.close()
        // a player that is closed before the page is there leaves nothing behind
        let quick = WidgetPage(api: api, player: "about:blank", patience: 0.4), e = quick.open(1)
        e.close()
        check(quick.web == nil && quick.count == 0, "widget page: closed before it opened")
    }
}
