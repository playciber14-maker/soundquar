import Foundation

/// A small repeatable random source, so the shuffle can be tested (SplitMix64).
struct QueueRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Repeat in the player bar (0.9.1): off, the whole list, one track. Kept between launches.
enum RepeatMode: String, CaseIterable, Equatable {
    case off, all, one
    /// What is stored ("off", "all", "one"); nothing or nonsense is off.
    static func stored(_ value: Any?) -> RepeatMode { (value as? String).flatMap(RepeatMode.init(rawValue:)) ?? .off }
    /// The button goes off → list → track → off.
    var following: RepeatMode {
        switch self { case .off: return .all; case .all: return .one; case .one: return .off }
    }
}

/// One place in the queue. The same track can stand in the queue twice (played, and again later), so every place has its
/// own number: the queue screen and dragging go by it.
struct QueueEntry: Identifiable, Equatable {
    enum Source: Equatable {
        case list       // from the list the user pressed Play in (or more of it, loaded later)
        case related    // "continue after the list": similar tracks
        case other      // a track from elsewhere put in with "Play next" / "Add to queue": plays once
    }
    let id: Int
    let track: Track
    let source: Source
    /// Put here by the user ("Play next" / "Add to queue").
    var queued = false
}

/// The queue of the app's own player (stage M3; places, editing and repeat in 0.9.1): the list the user pressed Play in,
/// what was put in by hand, what came after the list, the place in it, shuffle and repeat. Pure logic with no player inside,
/// so it can be tested.
///
/// Repeat of the list plays the round again as the queue shows it: the list tracks of this round (not the ones put in by
/// hand, not the similar tracks, not the ones taken out), in the same order, or mixed anew with shuffle on.
struct PlayQueue {
    enum Back: Equatable { case restart, track(Track), none }
    /// What follows when a track ends by itself: another track, the same one again (repeat; no new play report), nothing.
    enum Advance: Equatable { case track(Track), again, none }

    /// How many played places are kept before the current round (for Previous).
    static let historyLimit = 500

    /// Every list or similar track the queue has had, each once (more of the list never brings one twice).
    private(set) var tracks: [Track] = []
    private var known = Set<Int>()
    /// The list in its own order (shuffle off goes back to it).
    private var list: [Track] = []
    /// Played places, the current one, the ones to come.
    private(set) var entries: [QueueEntry] = []
    private(set) var cursor = 0
    /// Where the current round of the list starts in `entries` (repeat of the list plays it again).
    private var lapStart = 0
    /// List tracks of this round that stand before `lapStart` without a place of their own: shuffle was switched off in the
    /// middle, so what comes before the current track in the list belongs to the round too.
    private var lapHead: [Track] = []
    private var serial = 0
    /// List tracks the user took out (neither shuffle off nor the next round brings them back).
    private var removed = Set<Int>()
    /// "Clear next": the rest of a list that is still loading is not added any more.
    private(set) var closed = false
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off
    private var random: QueueRandom

    init(seed: UInt64 = UInt64.random(in: 0...UInt64.max)) { random = QueueRandom(seed: seed) }

    var isEmpty: Bool { entries.isEmpty }
    var currentEntry: QueueEntry? { entries.indices.contains(cursor) ? entries[cursor] : nil }
    var current: Track? { currentEntry?.track }
    /// The places after the current one, in playing order.
    var upcomingEntries: ArraySlice<QueueEntry> { entries.indices.contains(cursor) ? entries[(cursor + 1)...] : [] }
    /// The tracks after the current one, in playing order.
    var upcoming: [Track] { upcomingEntries.map(\.track) }
    var hasNext: Bool { cursor + 1 < entries.count }

    private mutating func makeEntries(_ list: [Track], _ source: QueueEntry.Source) -> [QueueEntry] {
        var out: [QueueEntry] = []
        out.reserveCapacity(list.count)
        for t in list { serial += 1; out.append(QueueEntry(id: serial, track: t, source: source)) }
        return out
    }

    /// Starts a list at `start` (by id; the first track when it is not in the list). The same track listed twice
    /// plays once. Repeat stays as it is.
    mutating func set(_ newList: [Track], start: Int? = nil, shuffle: Bool? = nil) {
        var seen = Set<Int>()
        list = newList.filter { seen.insert($0.id).inserted }
        tracks = list
        known = seen
        removed = []
        closed = false
        lapStart = 0
        lapHead = []
        if let s = shuffle { self.shuffle = s }
        let first = start.flatMap { id in list.firstIndex { $0.id == id } } ?? 0
        if self.shuffle, !list.isEmpty {
            var rest = list.indices.filter { $0 != first }.map { list[$0] }
            rest.shuffle(using: &random)
            entries = makeEntries([list[first]] + rest, .list)
            cursor = 0
        } else {
            entries = makeEntries(list, .list)
            cursor = list.isEmpty ? 0 : first
        }
    }

    /// Adds tracks to the end of the list (more of the same list). Tracks the queue already had (played or waiting) are
    /// dropped, so nothing plays twice. With shuffle on the new tracks are mixed among themselves. After "Clear next" nothing
    /// is added. Returns how many were added.
    @discardableResult
    mutating func append(_ more: [Track]) -> Int { add(more, as: .list) }

    /// Similar tracks after the end of the list ("continue after the list").
    @discardableResult
    mutating func appendRelated(_ more: [Track]) -> Int { add(more, as: .related) }

    private mutating func add(_ more: [Track], as source: QueueEntry.Source) -> Int {
        if source == .list, closed { return 0 }
        let fresh = more.filter { known.insert($0.id).inserted }
        guard !fresh.isEmpty else { return 0 }
        tracks += fresh
        if source == .list { list += fresh }
        if source == .list { keepRound() }
        var mixed = fresh
        if shuffle { mixed.shuffle(using: &random) }
        let new = makeEntries(mixed, source)
        // more of the list goes before similar tracks that may already wait at the end
        let at = source == .list ? (entries.indices.dropFirst(cursor + 1).first { entries[$0].source == .related } ?? entries.count)
                                 : entries.count
        entries.insert(contentsOf: new, at: at)
        return fresh.count
    }

    mutating func setRepeat(_ m: RepeatMode) { repeatMode = m }

    /// Next pressed by the user: the next place; at the end, with repeat of the list, the list again. Nil at the end of the
    /// queue (the current track stays). Repeat of one track does not hold the user back.
    @discardableResult
    mutating func next() -> Track? {
        if hasNext { cursor += 1; trimHistory(); return current }
        guard repeatMode == .all, wrap() else { return nil }
        return current
    }

    /// What Next would play (nothing moves).
    func peekNext() -> Track? {
        if hasNext { return entries[cursor + 1].track }
        guard repeatMode == .all, current != nil else { return nil }
        var r = random
        return nextLap(&r).first
    }

    /// The current track ended by itself.
    mutating func advance() -> Advance {
        guard let was = current else { return .none }
        if repeatMode == .one { return .again }
        if hasNext { cursor += 1; trimHistory(); return current.map { .track($0) } ?? .none }
        guard repeatMode == .all, wrap(), let n = current else { return .none }
        return n.id == was.id ? .again : .track(n)          // a round of one track: the same track again
    }

    /// What `advance` would bring (nothing moves): the crossfade opens it in advance.
    func peekAdvance() -> Track? {
        guard let was = current else { return nil }
        if repeatMode == .one { return was }
        return peekNext()
    }

    /// The tracks of the next round: the list tracks of this round, each once, in the order they stand; mixed with shuffle
    /// on (and then not starting with the track that just played).
    private func nextLap(_ r: inout QueueRandom) -> [Track] {
        var seen = Set<Int>()
        let head = lapHead.filter { !removed.contains($0.id) && seen.insert($0.id).inserted }
        var lap = head + entries[min(lapStart, entries.count)...].filter { $0.source == .list && seen.insert($0.track.id).inserted }.map(\.track)
        if shuffle, lap.count > 1 {
            lap.shuffle(using: &r)
            if lap.first?.id == current?.id { lap.append(lap.removeFirst()) }
        }
        return lap
    }

    /// Repeat of the list: the round starts again after the current place.
    private mutating func wrap() -> Bool {
        var r = random
        let lap = nextLap(&r)
        guard !lap.isEmpty else { return false }
        random = r
        entries = Array(entries[...cursor])
        lapStart = entries.count
        entries += makeEntries(lap, .list)
        cursor = lapStart
        lapHead = []
        trimHistory()
        return true
    }

    /// Before an edit: the user went back past the start of the round, so the round now starts at the current place (an edit
    /// moves the places after it, and a round starting at a stale place would lose a track).
    private mutating func keepRound() { lapStart = min(lapStart, cursor) }

    /// Played places before the current round beyond `historyLimit` are let go.
    private mutating func trimHistory() {
        let cut = min(lapStart, cursor) - Self.historyLimit
        guard cut > 0 else { return }
        entries.removeFirst(cut)
        cursor -= cut
        lapStart -= cut
    }

    /// Previous: a track that has played for more than 3 seconds starts over (as in every player); otherwise the track
    /// before it, or `.none` at the start of the queue.
    mutating func previous(position: Double) -> Back {
        if position > 3 { return .restart }
        guard cursor > 0 else { return current == nil ? .none : .restart }
        cursor -= 1
        return current.map { .track($0) } ?? .none
    }

    /// Switches shuffle on or off without changing the current track. What the user put in stays first. On: what already
    /// played stays behind, the rest is mixed. Off: back to the list's own order after the current track.
    mutating func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        guard currentEntry != nil else { return }
        keepRound()
        let up = Array(upcomingEntries)
        let queuedFirst = up.filter(\.queued)
        var rest: [QueueEntry]
        if on {
            rest = up.filter { !$0.queued }
            rest.shuffle(using: &random)
        } else {
            let lastListed = entries[...cursor].last { $0.source == .list }
            let place = lastListed.flatMap { e in list.firstIndex { $0.id == e.track.id } } ?? -1
            let waiting = Set(queuedFirst.map(\.track.id))
            let after = list[(place + 1)...].filter { !removed.contains($0.id) && !waiting.contains($0.id) }
            rest = makeEntries(Array(after), .list) + up.filter { !$0.queued && $0.source == .related }
            // the round is the list in its own order again: up to here without places, the rest waits
            lapHead = list[...place].filter { !removed.contains($0.id) && !waiting.contains($0.id) }
            lapStart = cursor + 1
        }
        entries = Array(entries[...cursor]) + queuedFirst + rest
    }

    /// Makes the track with this id current if it is in the queue (a click inside the list that is already playing).
    mutating func jump(to id: Int) -> Bool {
        guard let place = entries.firstIndex(where: { $0.track.id == id }) else { return false }
        cursor = place
        return true
    }

    // MARK: Editing (the queue screen, "Play next", "Add to queue")

    /// A click on a place in the queue screen: it becomes current (the ones jumped over count as played).
    mutating func jump(entry id: Int) -> Track? {
        guard let place = entries.firstIndex(where: { $0.id == id }) else { return nil }
        cursor = place
        trimHistory()
        return current
    }

    /// "Play next" (`next`: right after the current track) or "Add to queue" (after what the user already put in, before the
    /// rest of the list). The same track waiting further on is moved here, so it does not play twice. False with nothing playing.
    @discardableResult
    mutating func insert(_ t: Track, next: Bool) -> Bool {
        guard currentEntry != nil else { return false }
        keepRound()
        var up = Array(upcomingEntries)
        var moved = up.first { $0.track.id == t.id }
        up.removeAll { $0.track.id == t.id }
        if moved == nil { moved = makeEntries([t], .other).first }
        guard var e = moved else { return false }
        e.queued = true
        let at = next ? 0 : up.prefix(while: \.queued).count
        up.insert(e, at: at)
        entries = Array(entries[...cursor]) + up
        return true
    }

    /// Takes a waiting place out of the queue (the current and the played ones stay).
    @discardableResult
    mutating func remove(entry id: Int) -> Bool {
        guard let i = entries.firstIndex(where: { $0.id == id }), i > cursor else { return false }
        keepRound()
        let e = entries.remove(at: i)
        if e.source == .list { removed.insert(e.track.id) }
        return true
    }

    /// Dragging in the queue screen: `source` and `destination` count the waiting places (as SwiftUI's `onMove` does).
    mutating func moveUpcoming(from source: IndexSet, to destination: Int) {
        guard currentEntry != nil else { return }
        var up = Array(upcomingEntries)
        let picked = source.filter { up.indices.contains($0) }
        guard !picked.isEmpty else { return }
        keepRound()
        let moving = picked.map { up[$0] }
        let before = picked.filter { $0 < destination }.count
        up = up.enumerated().filter { !picked.contains($0.offset) }.map(\.element)
        up.insert(contentsOf: moving, at: min(max(0, destination - before), up.count))
        entries = Array(entries[...cursor]) + up
    }

    /// "Clear next": nothing waits after the current track; the rest of a list still loading is not added.
    mutating func clearUpcoming() {
        guard currentEntry != nil else { return }
        keepRound()
        for e in upcomingEntries where e.source == .list { removed.insert(e.track.id) }
        entries = Array(entries[...cursor])
        closed = true
    }
}

/// What the queue screen says comes after the last waiting track.
enum QueueTail: Equatable {
    case repeatOne, repeatAll, related, silence

    static func of(repeat r: RepeatMode, continueAfterList: Bool) -> QueueTail {
        switch r {
        case .one: return .repeatOne
        case .all: return .repeatAll
        case .off: return continueAfterList ? .related : .silence
        }
    }

    var text: String {
        switch self {
        case .repeatOne: return "Повтор трека: текущий трек будет играть снова"
        case .repeatAll: return "Повтор списка: дальше список сначала"
        case .related: return "Потом похожие треки (настройка «Продолжать после списка»)"
        case .silence: return "Потом тишина: «Продолжать после списка» выключено"
        }
    }
}
