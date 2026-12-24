import Foundation

/// Checks of the queue screen, "Play next" / "Add to queue" and repeat (0.9.1).
extension SelfTest {
    // MARK: The queue itself (pure logic)

    static func queueEditCheck() {
        let list = (1...6).map { track(nil, id: $0) }
        func ids<S: Sequence>(_ ts: S) -> [Int] where S.Element == QueueEntry { ts.map(\.track.id) }
        func t(_ id: Int) -> Track { track(nil, id: id) }

        // RepeatMode: stored value and the button's order
        check(RepeatMode.stored("one") == .one && RepeatMode.stored("all") == .all && RepeatMode.stored("off") == .off,
              "repeat: stored values are read")
        check(RepeatMode.stored(nil) == .off && RepeatMode.stored("x") == .off && RepeatMode.stored(5) == .off,
              "repeat: nothing or nonsense stored is off")
        check(RepeatMode.off.following == .all && RepeatMode.all.following == .one && RepeatMode.one.following == .off,
              "repeat: the button goes off → list → track → off")
        check(QueueTail.of(repeat: .one, continueAfterList: true) == .repeatOne && QueueTail.of(repeat: .all, continueAfterList: true) == .repeatAll
              && QueueTail.of(repeat: .off, continueAfterList: true) == .related && QueueTail.of(repeat: .off, continueAfterList: false) == .silence,
              "queue screen: says what comes after the list")

        // Play next / Add to queue: next right after the current track, add after what the user put in, before the list
        var q = PlayQueue(seed: 1)
        check(!q.insert(t(10), next: true) && q.isEmpty, "queue: nothing to put in while nothing plays")
        q.set(list, start: 1)
        q.insert(t(10), next: true)
        check(ids(q.upcomingEntries) == [10, 2, 3, 4, 5, 6], "queue: Play next goes right after the current track (\(ids(q.upcomingEntries)))")
        q.insert(t(11), next: false)
        check(ids(q.upcomingEntries) == [10, 11, 2, 3, 4, 5, 6], "queue: Add to queue goes after what the user put in (\(ids(q.upcomingEntries)))")
        q.insert(t(12), next: true); q.insert(t(13), next: false)
        check(ids(q.upcomingEntries) == [12, 10, 11, 13, 2, 3, 4, 5, 6], "queue: the order of both kinds (\(ids(q.upcomingEntries)))")
        check(q.upcomingEntries.prefix(4).allSatisfy { $0.queued && $0.source == .other } && !q.upcomingEntries.last!.queued,
              "queue: the ones put in are marked")
        q.insert(t(5), next: true)                                 // waits further on: moved, not doubled
        check(ids(q.upcomingEntries) == [5, 12, 10, 11, 13, 2, 3, 4, 6], "queue: a waiting track is moved up, not doubled (\(ids(q.upcomingEntries)))")
        check(q.upcomingEntries.first?.source == .list && q.upcomingEntries.first?.queued == true, "queue: a moved list track stays a list track")
        q.insert(t(1), next: false)                                // the current track: once more, later
        check(q.current?.id == 1 && ids(q.upcomingEntries).filter { $0 == 1 }.count == 1, "queue: the current track can be put in again")
        let entryIds = Set(q.entries.map(\.id))
        check(entryIds.count == q.entries.count, "queue: every place has its own number")

        // remove: only waiting places; a removed list track does not come back with shuffle off
        let five = q.upcomingEntries.first { $0.track.id == 5 }!.id
        check(q.remove(entry: five) && !ids(q.upcomingEntries).contains(5), "queue: a waiting track is taken out")
        check(!q.remove(entry: q.currentEntry!.id) && q.current?.id == 1, "queue: the current track cannot be taken out")
        q.setShuffle(true)
        check(Array(ids(q.upcomingEntries).prefix(5)) == [12, 10, 11, 13, 1] && Set(ids(q.upcomingEntries).dropFirst(5)) == [2, 3, 4, 6],
              "queue: shuffle on keeps what the user put in first (\(ids(q.upcomingEntries)))")
        q.setShuffle(false)
        check(ids(q.upcomingEntries) == [12, 10, 11, 13, 1, 2, 3, 4, 6], "queue: shuffle off: put-in first, then the list without the removed one (\(ids(q.upcomingEntries)))")

        // dragging (SwiftUI onMove offsets)
        var m = PlayQueue(seed: 1)
        m.set(list, start: 1)
        m.moveUpcoming(from: IndexSet(integer: 0), to: 3)
        check(ids(m.upcomingEntries) == [3, 4, 2, 5, 6], "queue: drag down (\(ids(m.upcomingEntries)))")
        m.moveUpcoming(from: IndexSet(integer: 4), to: 0)
        check(ids(m.upcomingEntries) == [6, 3, 4, 2, 5], "queue: drag up (\(ids(m.upcomingEntries)))")
        m.moveUpcoming(from: IndexSet([0, 2]), to: 5)
        check(ids(m.upcomingEntries) == [3, 2, 5, 6, 4], "queue: drag two at once (\(ids(m.upcomingEntries)))")
        m.moveUpcoming(from: IndexSet(integer: 9), to: 0)
        check(ids(m.upcomingEntries) == [3, 2, 5, 6, 4] && m.current?.id == 1, "queue: a drag out of range changes nothing")
        check(m.next()?.id == 3 && m.next()?.id == 2, "queue: plays in the dragged order")

        // a click on a place: it plays, the ones jumped over are behind
        var j = PlayQueue(seed: 1)
        j.set(list, start: 1)
        let fourth = j.upcomingEntries.first { $0.track.id == 4 }!.id
        check(j.jump(entry: fourth)?.id == 4 && ids(j.upcomingEntries) == [5, 6], "queue: a click plays that place")
        check(j.previous(position: 0) == .track(list[2]) && j.jump(entry: 999) == nil, "queue: what was jumped over is behind")

        // clear next: nothing waits, more of the list is not added, similar tracks still can be
        var c = PlayQueue(seed: 1)
        c.set(Array(list[0..<3]), start: 1)
        c.clearUpcoming()
        check(c.upcomingEntries.isEmpty && c.current?.id == 1 && !c.hasNext, "queue: Clear next empties what waits")
        check(c.append([t(7)]) == 0 && c.upcomingEntries.isEmpty, "queue: a list still loading adds nothing after Clear next")
        check(c.appendRelated([t(8)]) == 1 && ids(c.upcomingEntries) == [8] && c.upcomingEntries.first?.source == .related,
              "queue: similar tracks still come after Clear next")
        c.set(list, start: 2)
        check(c.append([t(9)]) == 1 && !c.closed, "queue: a new list opens again")

        // more of the list arriving after similar tracks were added goes before them
        var r = PlayQueue(seed: 1)
        r.set([list[0]])
        r.appendRelated([t(20)])
        r.append([t(2)])
        check(ids(r.upcomingEntries) == [2, 20], "queue: more of the list goes before similar tracks (\(ids(r.upcomingEntries)))")

        // repeat off: the end stays
        var o = PlayQueue(seed: 1)
        o.set(Array(list[0..<2]))
        check(o.advance() == .track(list[1]) && o.advance() == .none && o.current?.id == 2 && o.peekAdvance() == nil,
              "repeat off: the end of the queue stays on the last track")

        // repeat one: the same track again by itself, Next still moves on
        var one = PlayQueue(seed: 1)
        one.set(Array(list[0..<3]))
        one.setRepeat(.one)
        check(one.peekAdvance()?.id == 1 && one.advance() == .again && one.current?.id == 1, "repeat one: the track ends and comes again")
        check(one.next()?.id == 2 && one.current?.id == 2, "repeat one: Next still moves to the next track")
        check(one.previous(position: 0) == .track(list[0]), "repeat one: Previous still goes back")
        _ = one.next(); _ = one.next()
        check(one.current?.id == 3 && one.next() == nil, "repeat one: Next at the end of the list stops there (no round)")

        // repeat the list: the round starts again, the same order; Next at the end too
        var all = PlayQueue(seed: 1)
        all.set(Array(list[0..<3]), start: 2)
        all.setRepeat(.all)
        check(all.advance() == .track(list[2]), "repeat list: plays on")
        check(all.peekAdvance()?.id == 1 && all.advance() == .track(list[0]), "repeat list: after the last track the list starts again from its first")
        check(ids(all.upcomingEntries) == [2, 3], "repeat list: the whole list waits again (\(ids(all.upcomingEntries)))")
        check(all.previous(position: 0) == .track(list[2]), "repeat list: Previous goes back over the start of the round")
        _ = all.next(); _ = all.next(); _ = all.next()
        check(all.current?.id == 3 && all.peekNext()?.id == 1 && all.next()?.id == 1, "repeat list: Next at the end starts the round again")

        // the round is the queue as shown: no put-in track, no similar track, no removed track; dragged order kept
        var lap = PlayQueue(seed: 1)
        lap.set(Array(list[0..<4]))
        lap.setRepeat(.all)
        lap.insert(t(30), next: true)
        lap.remove(entry: lap.upcomingEntries.first { $0.track.id == 3 }!.id)
        lap.moveUpcoming(from: IndexSet(integer: 2), to: 1)          // [30, 2, 4] → [30, 4, 2]
        lap.appendRelated([t(40)])
        var heard = [lap.current!.id]
        for _ in 0..<5 { if case .track(let n) = lap.advance() { heard.append(n.id) } }
        check(heard == [1, 30, 4, 2, 40, 1], "repeat list: the round is the list as shown (\(heard))")
        check(ids(lap.upcomingEntries) == [4, 2], "repeat list: the next round has no put-in, removed or similar track (\(ids(lap.upcomingEntries)))")

        // a round of one track: the same track again (no new play report)
        var single = PlayQueue(seed: 1)
        single.set([list[0]])
        single.setRepeat(.all)
        check(single.peekAdvance()?.id == 1 && single.advance() == .again && single.current?.id == 1, "repeat list of one track: it comes again")

        // a round with nothing of the list left (all cleared): nothing
        var none = PlayQueue(seed: 1)
        none.set([list[0]])
        none.setRepeat(.all)
        none.insert(t(50), next: true)
        _ = none.advance()
        check(none.current?.id == 50 && none.advance() == .track(list[0]), "repeat list: a put-in track is followed by the round")

        roundSetCheck(list)

        // shuffle + repeat the list: each track once per round, the round mixed anew, not the same track twice in a row,
        // and the peek (crossfade) always matches what really comes
        var sh = PlayQueue(seed: 5)
        sh.set(list, start: 3, shuffle: true)
        sh.setRepeat(.all)
        var rounds: [[Int]] = [[sh.current!.id]]
        var peeksMatch = true
        for _ in 0..<17 {
            let peek = sh.peekAdvance()
            guard case .track(let n) = sh.advance() else { peeksMatch = false; break }
            if peek?.id != n.id { peeksMatch = false }
            if rounds.last!.count == 6 { rounds.append([]) }
            rounds[rounds.count - 1].append(n.id)
        }
        check(rounds.count == 3 && rounds.allSatisfy { Set($0) == Set(1...6) && $0.count == 6 }, "repeat list + shuffle: every track once per round (\(rounds))")
        check(rounds[0] != rounds[1] || rounds[1] != rounds[2], "repeat list + shuffle: the rounds are mixed anew (\(rounds))")
        check(rounds[0].last != rounds[1].first && rounds[1].last != rounds[2].first, "repeat list + shuffle: no track twice in a row over a round")
        check(peeksMatch, "repeat list + shuffle: what is opened in advance is what plays")
        // the same over many seeds and a short list (one chance in three per round without the rule): never one track twice in a row
        var twice: [UInt64] = []
        for seed in UInt64(1)...40 {
            var s3 = PlayQueue(seed: seed)
            s3.set(Array(list[0..<3]), start: 1, shuffle: true)
            s3.setRepeat(.all)
            var prev = s3.current!.id
            for _ in 0..<12 {
                guard case .track(let n) = s3.advance() else { twice.append(seed); break }
                if n.id == prev { twice.append(seed); break }
                prev = n.id
            }
        }
        check(twice.isEmpty, "repeat list + shuffle: a new round never starts with the track that just played (seeds \(twice))")

        // a long list played round and round keeps a bounded history and Previous still works
        var big = PlayQueue(seed: 2)
        big.set((1...1200).map { t($0) })
        big.setRepeat(.all)
        for _ in 0..<2500 { _ = big.advance() }
        check(big.entries.count <= 1200 + PlayQueue.historyLimit + 1 && big.current != nil, "queue: history stays bounded (\(big.entries.count))")
        let before = big.current!.id
        if case .track(let p) = big.previous(position: 0) { check(p.id != before, "queue: Previous after many rounds") }
        else { check(false, "queue: Previous after many rounds") }

        // big playlists: batches of 50 and editing stay fast
        var fast = PlayQueue(seed: 3)
        let t0 = Date()
        fast.set((1...50).map { t($0) })
        for b in 1..<100 { fast.append((b * 50 + 1...b * 50 + 50).map { t($0) }) }
        for i in 0..<50 { fast.insert(t(100_000 + i), next: i % 2 == 0) }
        for i in 0..<50 { fast.moveUpcoming(from: IndexSet(integer: i * 7), to: i) }
        let spent = Date().timeIntervalSince(t0)
        check(fast.tracks.count == 5000 && fast.upcomingEntries.count == 5049 && spent < 2.5,
              "queue: 5000 tracks in batches of 50 and 100 edits (\(fast.upcomingEntries.count), \(String(format: "%.3f", spent)) s)")
    }

    // MARK: Repeat in the player (tone files)

    /// Repeat of the list keeps every track of the list, whatever was done to the queue in the middle of a round.
    private static func roundSetCheck(_ list: [Track]) {        // the tracks 1...6
        func round(_ q: inout PlayQueue, _ n: Int) -> [Int] {   // the next whole round, after what still waits
            while q.hasNext { _ = q.advance() }
            return (0..<n).map { _ in if case .track(let t) = q.advance() { return t.id }; return 0 }
        }
        func queue(_ start: Int, shuffle: Bool) -> PlayQueue {
            var q = PlayQueue(seed: 5)
            q.set(list, start: start, shuffle: shuffle)
            q.setRepeat(.all)
            return q
        }
        // shuffle switched off in the middle: the tracks before the current one belong to the round too
        var off = queue(3, shuffle: true)
        off.setShuffle(false)
        let waits = off.upcoming.map(\.id)
        var heard = round(&off, 7)
        check(waits == [4, 5, 6] && heard == [1, 2, 3, 4, 5, 6, 1], "repeat list: shuffle switched off: the round is the whole list (\(waits), \(heard))")
        var later = queue(3, shuffle: true)
        later.next()
        later.insert(later.upcoming[1], next: true)
        later.setShuffle(false)
        heard = round(&later, 6)
        check(heard.sorted() == [1, 2, 3, 4, 5, 6], "repeat list: the same with a track put in by hand (\(heard))")
        var again = queue(3, shuffle: true)
        again.setShuffle(false)
        again.setShuffle(true)
        heard = round(&again, 6)
        check(heard.sorted() == [1, 2, 3, 4, 5, 6], "repeat list: shuffle off and on again loses nothing (\(heard))")
        var late = queue(6, shuffle: true)                      // 6 has played out of turn; the round goes in the list's order
        while late.current?.id != 2 { late.next() }
        late.setShuffle(false)
        heard = round(&late, 6)
        check(heard == [1, 2, 3, 4, 5, 6], "repeat list: shuffle switched off: the round goes in the list's order (\(heard))")
        _ = late.advance()                                      // the round after that one starts
        late.moveUpcoming(from: IndexSet(integer: 4), to: 0)
        heard = round(&late, 6)
        check(heard == [1, 6, 2, 3, 4, 5], "repeat list: a drag in the round after that is kept (\(heard))")
        // a track taken out stays out of the later rounds
        var out = queue(1, shuffle: false)
        out.remove(entry: out.upcomingEntries.first { $0.track.id == 4 }!.id)
        _ = round(&out, 1)
        out.setShuffle(true)
        out.setShuffle(false)
        let second = out.upcoming.map(\.id)
        heard = round(&out, 6)
        check(second == [2, 3, 5, 6] && heard == [1, 2, 3, 5, 6, 1], "repeat list: a track taken out stays out of later rounds (\(second), \(heard))")
        // back over the start of the round, then an edit
        func back() -> PlayQueue {
            var q = queue(1, shuffle: false)
            _ = round(&q, 1)
            _ = q.previous(position: 0)
            _ = q.previous(position: 0)
            return q                                            // plays 5; 6 and the new round wait
        }
        var gone = back()
        gone.remove(entry: gone.upcomingEntries.first!.id)
        heard = round(&gone, 5)
        check(heard.sorted() == [1, 2, 3, 4, 5], "repeat list: Previous over the round, then × (\(heard))")
        var moved = back()
        moved.moveUpcoming(from: IndexSet(integer: 1), to: 0)
        heard = round(&moved, 6)
        check(heard.sorted() == [1, 2, 3, 4, 5, 6], "repeat list: Previous over the round, then a drag (\(heard))")
        var put = back()
        put.insert(track(nil, id: 9), next: true)
        heard = round(&put, 6)
        check(heard.sorted() == [1, 2, 3, 4, 5, 6], "repeat list: Previous over the round, then Play next (\(heard))")
        var mixed = back()
        mixed.setShuffle(true)
        heard = round(&mixed, 6)
        check(heard.sorted() == [1, 2, 3, 4, 5, 6], "repeat list: Previous over the round, then shuffle (\(heard))")
        var cleared = back()
        cleared.clearUpcoming()
        check(cleared.advance() == .again, "repeat list: Previous over the round, then Clear next: only the current track is left")
    }

    @MainActor static func repeatPlaybackCheck() {
        struct Boom: Error {}
        let fast = RetryPolicy(delays: [0.01, 0.01, 0.01])
        let two = toneFile(seconds: 2.0, name: "rp-two", amplitude: 0), four = toneFile(seconds: 4.0, name: "rp-four", amplitude: 0)
        defer { try? FileManager.default.removeItem(at: two); try? FileManager.default.removeItem(at: four) }
        let list = (1...4).map { track(nil, id: $0) }

        /// Counts the starts over of the shown track (its time jumps back to the start).
        final class Loops { var count = 0; var last = 0.0; var titles: [String] = [] }
        func watch(_ pb: NativePlayback, _ l: Loops) {
            pb.onState = { s in
                if l.titles.last != s.title { l.titles.append(s.title); l.last = s.position; return }
                if l.last > 1.2, s.position < 0.4 { l.count += 1 }
                l.last = s.position
            }
        }

        // repeat one: the track plays again in place (no new address, no new play report); Next moves on and repeats that one
        do {
            var reported: [Int] = [], asked: [Int] = [], moreAsked = 0
            let pb = NativePlayback(policy: fast, resolve: { asked.append($0.id); return StreamSource(url: two) },
                                    report: { reported.append($0.id) }, more: { _ in moreAsked += 1; return [] }, hasOutput: { true })
            pb.setVolume(0)
            let l = Loops(); watch(pb, l)
            pb.setRepeat(.one)
            pb.start(list[0], in: Array(list[0..<2]), shuffle: false)
            check(pb.state.repeatMode == .one, "repeat one: the bar shows it")
            pump(9) { l.count >= 2 }
            check(l.count >= 2 && pb.state.title == "t1" && pb.state.playing, "repeat one: the track starts over by itself (\(l.count))")
            check(reported == [1] && asked == [1], "repeat one: one play report and one address for all the rounds (\(reported), \(asked))")
            check(moreAsked == 0, "repeat one: no similar tracks are asked for")
            pb.next()
            pump(4) { reported == [1, 2] }
            check(pb.state.title == "t2" && reported == [1, 2], "repeat one: Next still switches the track (\(pb.state.title))")
            l.count = 0
            pump(5) { l.count >= 1 }
            check(pb.state.title == "t2" && l.count >= 1 && reported == [1, 2], "repeat one: then the new track repeats (\(l.count))")
            pb.previous()
            check(pb.state.title == "t2" || pb.state.title == "t1", "repeat one: Previous works")
            pb.deactivate()
        }
        // repeat the list: round after round, each start reported; similar tracks are not asked for
        do {
            var reported: [Int] = [], moreAsked = 0
            let pb = NativePlayback(policy: fast, resolve: { _ in StreamSource(url: two) }, report: { reported.append($0.id) },
                                    more: { _ in moreAsked += 1; return [list[3]] }, hasOutput: { true })
            pb.setVolume(0)
            pb.setRepeat(.all)
            pb.start(list[0], in: Array(list[0..<2]), shuffle: false)
            pump(12) { reported.count >= 4 }
            check(Array(reported.prefix(4)) == [1, 2, 1, 2], "repeat list: the list plays again (\(reported))")
            check(moreAsked == 0 && !pb.queue.tracks.contains { $0.id == 4 }, "repeat list: comes before similar tracks (\(moreAsked))")
            // switched off at the last track: the list ends there and similar tracks follow as before
            pump(5) { pb.state.title == "t2" }
            pb.setRepeat(.off)
            pump(5) { reported.last == 4 }
            check(reported.last == 4 && moreAsked == 1, "repeat off again: after the list similar tracks follow (\(reported))")
            pb.deactivate()
        }
        // a round of one track (repeat the list, one track): like repeat one, no new report
        do {
            var reported: [Int] = [], asked = 0
            let pb = NativePlayback(policy: fast, resolve: { _ in asked += 1; return StreamSource(url: two) }, report: { reported.append($0.id) }, hasOutput: { true })
            pb.setVolume(0)
            let l = Loops(); watch(pb, l)
            pb.setRepeat(.all)
            pb.start(list[0], in: [list[0]], shuffle: false)
            pump(6) { l.count >= 1 }
            check(l.count >= 1 && reported == [1] && asked == 1, "repeat list of one track: plays again, reported once (\(l.count), \(reported))")
            pb.deactivate()
        }
        // crossfade + repeat one: no transition into itself, the track ends and starts over; no second player
        do {
            var asked: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { asked.append($0.id); return StreamSource(url: four) }, report: { _ in },
                                    hasOutput: { true }, crossfade: { 1.5 }, prepareLead: 1.0)
            pb.setVolume(0.5)
            let l = Loops(); watch(pb, l)
            pb.setRepeat(.one)
            pb.start(list[0], in: Array(list[0..<3]), shuffle: false)
            var crossed = false, opened = false, overlap = false
            pump(11) {
                if pb.crossfading { crossed = true }
                if pb.preparedId != nil { opened = true }
                if pb.playersForTests.other.running { overlap = true }
                return l.count >= 2
            }
            check(l.count >= 2 && !crossed && !opened && !overlap && pb.state.title == "t1",
                  "crossfade + repeat one: no transition, the track starts over (\(l.count), \(crossed), \(opened), \(overlap))")
            check(asked == [1] && pb.playersForTests.current.level == 0.5, "crossfade + repeat one: one address, full loudness (\(asked))")
            pb.deactivate()
        }
        // crossfade + repeat the list: the transition also joins the end of the list to its start, once
        do {
            var titles: [String] = [], reported: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { _ in StreamSource(url: four) }, report: { reported.append($0.id) },
                                    hasOutput: { true }, crossfade: { 1.5 }, prepareLead: 1.0)
            pb.setVolume(0.5)
            pb.onState = { s in if titles.last != s.title { titles.append(s.title) } }
            pb.setRepeat(.all)
            pb.start(list[0], in: Array(list[0..<2]), shuffle: false)
            var crossedIntoFirst = false
            pump(12) {
                if pb.crossfading, pb.state.title == "t1", titles.count >= 3 { crossedIntoFirst = true }
                return titles.count >= 3 && !pb.crossfading
            }
            check(titles.prefix(3) == ["t1", "t2", "t1"] && crossedIntoFirst, "crossfade + repeat list: the end crossfades into the start (\(titles))")
            check(reported.prefix(3) == [1, 2, 1], "crossfade + repeat list: each start reported once (\(reported))")
            pb.deactivate()
        }
        // crossfade + a round of one track: no transition into itself
        do {
            let pb = NativePlayback(policy: fast, resolve: { _ in StreamSource(url: four) }, report: { _ in },
                                    hasOutput: { true }, crossfade: { 1.5 }, prepareLead: 1.0)
            pb.setVolume(0)
            let l = Loops(); watch(pb, l)
            pb.setRepeat(.all)
            pb.start(list[0], in: [list[0]], shuffle: false)
            var crossed = false
            pump(6) { if pb.crossfading || pb.preparedId != nil { crossed = true }; return l.count >= 1 }
            check(l.count >= 1 && !crossed, "crossfade + repeat list of one track: no transition into itself")
            pb.deactivate()
        }
        // a broken track with repeat one: it is skipped (not tried in a circle), the next one plays
        do {
            var asked: [Int] = [], reported: [Int] = [], notices: [String] = []
            let pb = NativePlayback(policy: fast, resolve: { t in
                asked.append(t.id)
                if t.id == 1 { throw SCApi.ApiError.http("http_404") }
                return StreamSource(url: two)
            }, report: { reported.append($0.id) }, hasOutput: { true })
            pb.setVolume(0)
            pb.onNotice = { notices.append($0) }
            pb.setRepeat(.one)
            pb.start(list[0], in: Array(list[0..<2]), shuffle: false)
            pump(5) { reported == [2] }
            check(reported == [2] && asked.filter { $0 == 1 }.count == 1, "repeat one + broken track: skipped once, the next plays (\(asked))")
            pb.deactivate()
        }
        // repeat the list where nothing plays: it stops after one round, not after going round and round
        do {
            var asked: [Int] = [], notices: [String] = []
            let pb = NativePlayback(policy: fast, resolve: { asked.append($0.id); throw Boom() }, report: { _ in }, hasOutput: { true })
            pb.setVolume(0)
            pb.onNotice = { notices.append($0) }
            pb.setRepeat(.all)
            pb.start(list[0], in: Array(list[0..<2]), shuffle: false)
            pump(8) { pb.stopped }
            pump(0.5) { false }
            check(pb.stopped && Set(asked) == [1, 2] && asked.count <= 2 * 4, "repeat list + nothing plays: stops after the round (\(asked))")
            check(notices.last?.hasPrefix("Не удалось сыграть «t2»") == true && !notices.contains { $0.hasPrefix("Подряд") },
                  "repeat list + nothing plays: one honest message (\(notices))")
            pb.deactivate()
        }
        // repeat the list of one broken track: stops at once
        do {
            var asked: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { asked.append($0.id); throw Boom() }, report: { _ in }, hasOutput: { true })
            pb.setVolume(0)
            pb.setRepeat(.all)
            pb.start(list[0], in: [list[0]], shuffle: false)
            pump(6) { pb.stopped }
            pump(0.5) { false }
            check(pb.stopped && Set(asked) == [1], "repeat list of one broken track: stops (\(asked))")
            pb.deactivate()
        }
        // the player itself holds the end for the sleep timer "end of track" (in case the timer's own pause comes too late):
        // repeat one does not start over; repeat the list only opens the next track, paused and not reported
        do {
            var reported: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { _ in StreamSource(url: two) }, report: { reported.append($0.id) },
                                    hasOutput: { true }, stopAtEnd: { true })
            pb.setVolume(0)
            let l = Loops(); watch(pb, l)
            pb.setRepeat(.one)
            pb.start(list[0], in: Array(list[0..<2]), shuffle: false)
            pump(4) { reported == [1] }
            pump(3.5) { false }
            check(l.count == 0 && !pb.state.playing && pb.state.title == "t1" && reported == [1],
                  "sleep hold + repeat one: the track ends and stays ended (\(l.count), \(pb.state.playing), \(reported))")
            pb.deactivate()
        }
        do {
            var reported: [Int] = []
            let pb = NativePlayback(policy: fast, resolve: { _ in StreamSource(url: two) }, report: { reported.append($0.id) },
                                    hasOutput: { true }, stopAtEnd: { true })
            pb.setVolume(0)
            pb.setRepeat(.all)
            pb.start(list[0], in: Array(list[0..<2]), shuffle: false)
            pump(4) { reported == [1] }
            pump(3.5) { false }
            check(!pb.state.playing && pb.state.title == "t2" && reported == [1],
                  "sleep hold + repeat list: the next track waits, paused, not reported (\(pb.state.title), \(reported))")
            pb.deactivate()
        }
        // the queue screen's commands
        do {
            var reported: [Int] = [], told = 0
            let pb = NativePlayback(policy: fast, resolve: { _ in StreamSource(url: four) }, report: { reported.append($0.id) }, hasOutput: { true })
            pb.setVolume(0)
            pb.onQueue = { told += 1 }
            check(!pb.enqueue(list[2], next: true) && pb.active && pb.state.title == "t3", "queue: Play next with nothing playing starts the track")
            pump(4) { reported == [3] }
            check(told > 0, "queue: the queue screen is told of changes")
            check(pb.enqueue(list[0], next: false) && pb.enqueue(list[1], next: true), "queue: tracks put in while playing")
            check(pb.queue.upcomingEntries.map(\.track.id) == [2, 1], "queue: in the right order (\(pb.queue.upcomingEntries.map(\.track.id)))")
            let one = pb.queue.upcomingEntries.last!.id
            pb.playQueued(entry: one)
            pump(4) { reported == [3, 1] }
            check(pb.state.title == "t1" && reported == [3, 1], "queue: a click in the queue plays that track (\(reported))")
            let at = pb.state.position
            pb.playQueued(entry: pb.queue.currentEntry!.id)
            pump(1.5) { reported.count > 2 }
            check(reported == [3, 1] && pb.state.title == "t1" && pb.state.position >= at,
                  "queue: a click on the current track does nothing (\(reported), \(at) → \(pb.state.position))")
            pb.enqueue(list[3], next: true)
            pb.removeQueued(entry: pb.queue.upcomingEntries.first!.id)
            check(pb.queue.upcomingEntries.isEmpty, "queue: removing a track")
            pb.deactivate()
        }
    }

    // MARK: Repeat with the sleep timer, the keys and the setting (the bridge)

    @MainActor static func queueBridgeCheck() {
        let suiteName = "SoundQuar.selftest.repeat.\(UUID().uuidString.prefix(8))"
        guard let store = UserDefaults(suiteName: suiteName) else { check(false, "repeat: a test store"); return }
        defer { store.removePersistentDomain(forName: suiteName) }
        let realRepeat = UserDefaults.standard.object(forKey: "repeatMode") as? String
        let two = toneFile(seconds: 2.0, name: "rb-two", amplitude: 0)
        defer { try? FileManager.default.removeItem(at: two) }
        let fast = RetryPolicy(delays: [0.01])
        let list = (1...3).map { track(nil, id: $0) }

        // the setting is kept between launches (in its own store here)
        do {
            let b = NowPlayingBridge()
            b.repeatStore = store
            check(b.repeatWanted == .off, "repeat: off when nothing is stored")
            b.cycleRepeat()
            check(b.repeatWanted == .all && store.string(forKey: "repeatMode") == "all", "repeat: the button stores the list")
            b.cycleRepeat()
            check(b.repeatWanted == .one && store.string(forKey: "repeatMode") == "one" && b.queue.repeatMode == .one, "repeat: then one track")
            let again = NowPlayingBridge()
            again.repeatStore = store
            check(again.repeatWanted == .one, "repeat: a new launch reads it back")
            again.cycleRepeat()
            check(again.repeatWanted == .off && store.string(forKey: "repeatMode") == "off", "repeat: and off")
            store.set("one", forKey: "repeatMode")
        }
        check(UserDefaults.standard.object(forKey: "repeatMode") as? String == realRepeat, "repeat: this Mac's own setting is not touched")

        func bridge(_ reported: @escaping (Int) -> Void = { _ in }) -> NowPlayingBridge {
            let b = NowPlayingBridge()
            b.repeatStore = store
            b.useNative(NativePlayback(policy: fast, resolve: { _ in StreamSource(url: two) }, report: { reported($0.id) },
                                       hasOutput: { true }, stopAtEnd: { [weak b] in b?.sleep.mode == .endOfTrack }))
            b.setVolume(0.5, commit: false)
            return b
        }

        // the keys (media keys, menu, mini player) go the same way: Next switches the track with repeat one
        do {
            store.set("one", forKey: "repeatMode")
            let b = bridge()
            check(b.repeatWanted == .one, "repeat: the bridge starts with the stored setting")
            b.play(list[0], in: list)
            check(b.state.repeatMode == .one && b.queue.repeatMode == .one, "repeat: the player and the queue screen show repeat one")
            pump(3) { b.state.playing }
            b.send(.next)
            check(b.state.title == "t2", "repeat one: the Next key switches the track (\(b.state.title))")
            b.send(.previous)
            check(b.state.title == "t1", "repeat one: the Previous key goes back (\(b.state.title))")
            b.enqueue(list[2], next: true)
            check(b.queue.upcoming.first?.track.id == 3 && b.queue.current?.track.id == 1, "queue screen: shows Play next at the top")
            b.clearUpcoming()
            check(b.queue.upcoming.isEmpty, "queue screen: Clear next empties it")
            b.toggleQueue()
            check(b.presence.queueOpen, "queue screen: opens")
            b.toggleQueue()
            check(!b.presence.queueOpen, "queue screen: closes")
            b.send(.pause)
        }
        // sleep timer "end of track" with repeat one: the track ends and does not start again
        do {
            store.set("one", forKey: "repeatMode")
            var reported: [Int] = []
            let b = bridge { reported.append($0) }
            b.play(list[0], in: list)
            pump(3) { b.state.playing && b.state.duration > 0 }
            b.sleep.start(.endOfTrack)
            check(b.sleep.mode == .endOfTrack, "sleep + repeat one: the timer waits for the end of the track")
            pump(6) { b.sleep.mode == nil }
            pump(2.5) { false }
            check(b.sleep.mode == nil && !b.state.playing && b.state.title == "t1" && reported == [1],
                  "sleep + repeat one: paused at the end, not started again (\(b.state.playing), \(reported))")
            check(b.outputVolume == 0.5, "sleep + repeat one: the loudness is back for the morning (\(b.outputVolume))")
        }
        // sleep timer "end of track" with repeat the list: the next track waits, paused and not reported
        do {
            store.set("all", forKey: "repeatMode")
            var reported: [Int] = []
            let b = bridge { reported.append($0) }
            b.play(list[0], in: Array(list[0..<2]))
            pump(3) { b.state.playing && b.state.duration > 0 }
            b.sleep.start(.endOfTrack)
            pump(6) { b.sleep.mode == nil }
            pump(2.5) { false }
            check(b.sleep.mode == nil && !b.state.playing && reported == [1], "sleep + repeat list: nothing plays after the end (\(b.state.title), \(reported))")
        }
        // sleep timer of minutes with repeat one: the pause is not undone by the repeat
        do {
            store.set("one", forKey: "repeatMode")
            let b = bridge()
            var clock = Date()
            b.sleep.now = { clock }
            b.sleep.ticksByItself = false
            b.play(list[0], in: list)
            pump(3) { b.state.playing }
            b.sleep.start(.minutes(15))
            clock = clock.addingTimeInterval(901); b.sleep.tick()
            check(!b.state.playing, "sleep + repeat one: the timer pauses")
            pump(3) { b.state.playing }
            clock = clock.addingTimeInterval(3); b.sleep.tick()
            check(!b.state.playing && b.sleep.mode == nil, "sleep + repeat one: stays paused (no repeat after the pause)")
        }
        store.removeObject(forKey: "repeatMode")
    }
}
