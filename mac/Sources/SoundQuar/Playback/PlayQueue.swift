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

/// The queue of the app's own player (stage M3): the tracks of the list the user pressed Play in, the place in it,
/// and the shuffle. Pure logic with no player inside, so it can be tested. The site used to decide what comes next;
/// now the app does.
struct PlayQueue {
    enum Back: Equatable { case restart, track(Track), none }

    private(set) var tracks: [Track] = []
    private var order: [Int] = []           // positions in `tracks`, in the order they play
    private var cursor = 0                  // place in `order` of the current track
    private(set) var shuffle = false
    private var random: QueueRandom

    init(seed: UInt64 = UInt64.random(in: 0...UInt64.max)) { random = QueueRandom(seed: seed) }

    var isEmpty: Bool { tracks.isEmpty }
    var current: Track? { order.indices.contains(cursor) ? tracks[order[cursor]] : nil }
    /// The tracks after the current one, in playing order.
    var upcoming: [Track] { order.indices.contains(cursor) ? order[(cursor + 1)...].map { tracks[$0] } : [] }
    var hasNext: Bool { cursor + 1 < order.count }

    /// Starts a list at `start` (by id; the first track when it is not in the list). The same track listed twice
    /// plays once.
    mutating func set(_ list: [Track], start: Int? = nil, shuffle: Bool? = nil) {
        var seen = Set<Int>()
        tracks = list.filter { seen.insert($0.id).inserted }
        if let s = shuffle { self.shuffle = s }
        let first = start.flatMap { id in tracks.firstIndex { $0.id == id } } ?? 0
        if self.shuffle {
            var rest = Array(tracks.indices).filter { $0 != first }
            rest.shuffle(using: &random)
            order = tracks.isEmpty ? [] : [first] + rest
            cursor = 0
        } else {
            order = Array(tracks.indices)
            cursor = first
        }
    }

    /// Adds tracks to the end of the queue (more of the same list, or what to play after the list). Tracks already in
    /// the queue (played or waiting) are dropped, so nothing plays twice. With shuffle on the new tracks are mixed among
    /// themselves. Returns how many were added.
    @discardableResult
    mutating func append(_ list: [Track]) -> Int {
        var seen = Set(tracks.map(\.id))
        let fresh = list.filter { seen.insert($0.id).inserted }
        guard !fresh.isEmpty else { return 0 }
        let base = tracks.count
        tracks += fresh
        var added = Array(base..<tracks.count)
        if shuffle { added.shuffle(using: &random) }
        order += added
        return fresh.count
    }

    /// Moves to the next track and returns it; nil at the end of the queue (the current track stays).
    @discardableResult
    mutating func next() -> Track? {
        guard hasNext else { return nil }
        cursor += 1
        return current
    }

    /// Previous: a track that has played for more than 3 seconds starts over (as in every player); otherwise the track
    /// before it, or `.none` at the start of the queue.
    mutating func previous(position: Double) -> Back {
        if position > 3 { return .restart }
        guard cursor > 0 else { return current == nil ? .none : .restart }
        cursor -= 1
        return current.map { .track($0) } ?? .none
    }

    /// Switches shuffle on or off without changing the current track. On: what already played stays behind, the
    /// rest is mixed. Off: back to the list's own order, continuing after the current track.
    mutating func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        guard order.indices.contains(cursor) else { return }
        if on {
            var rest = Array(order[(cursor + 1)...])
            rest.shuffle(using: &random)
            order = Array(order[...cursor]) + rest
        } else {
            let place = order[cursor]
            order = Array(tracks.indices)
            cursor = place
        }
    }

    /// Makes the track with this id current if it is in the queue (a click inside the list that is already playing).
    mutating func jump(to id: Int) -> Bool {
        guard let place = order.firstIndex(where: { tracks[$0].id == id }) else { return false }
        cursor = place
        return true
    }
}
