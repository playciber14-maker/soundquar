import Foundation
import simd

/// Everything that moves on the light table, without any drawing: the song's place, the spine, the breathing record, the
/// garland, the films with their gestures. `step` moves it by a moment; the numbers are the approved mockup's.
@MainActor
final class XRayModel {
    /// full: as in the mockup; calm: no gestures of their own, no wave along the spine; still: one picture.
    enum Motion { case full, calm, still }

    struct Film {
        let key: String, scene: XRayFilm
        var x = 0.0, tx = 0.0, y = 0.0, ty = 0.0, wait = 0.0        // place and where it is going
        var a = 0.0, v = 0.0                                       // swing on its clip
        var hot = 0.0, press = 0.0, op = 0.0, sway = -1.0
        var hover = false, gone = false, lx: Double?
    }
    /// The state every film picture shares: its gesture, the swing of its toy.
    struct Scene { var g = -1.0, pend = 0.0, pv = 0.0, cool = 0.0, dirty = true }

    struct Lamp { let swag: Int, t: Double, color: Int; var b = 0.0, off = 0.0, next: Double, pos = SIMD2<Double>(0, 0) }

    struct Spine {
        var n = 0
        var amp: [Double] = [], lit: [Double] = [], flash: [Double] = [], y: [Double] = [], vy: [Double] = [], hov: [Double] = []
        var on: [Bool] = [], want: [Bool] = [], at: [Double] = []
        /// Another number of vertebrae: every new one starts as the old one that stood at its place.
        mutating func resize(_ m: Int) {
            guard m != n else { return }
            let old = self, N = n
            func pick<T>(_ a: [T], _ none: T) -> [T] { (0..<m).map { N == 0 ? none : a[min(N - 1, $0 * N / m)] } }
            n = m
            amp = pick(old.amp, 0.02); lit = pick(old.lit, 0); on = pick(old.on, false); want = pick(old.want, false); at = pick(old.at, 0)
            flash = .init(repeating: 0, count: m); y = flash; vy = flash; hov = flash
        }
    }

    // what is shown
    var motion: Motion = .full { didSet { if motion != oldValue { settlePoses() } } }
    var newYear = true { didSet { if newYear != oldValue { settlePoses(); setFilms(films.filter { !$0.gone }.map(\.key)) } } }
    let hasRecord: Bool, hasSpine: Bool
    /// The small spines have as many vertebrae as look like vertebrae at their size; the big one has one for every 4 seconds.
    var fixedVertebrae: Int? { didSet { if fixedVertebrae != oldValue { recount() } } }

    // the song
    private(set) var t = 0.0, duration = 0.0, playing = false, liked = false
    private var bars: [Double] = []
    private var target: [Double] = []
    private var ampAt = -9.0

    // the picture
    private(set) var now = 0.0, e = 0.0, loud = 0.4, slow = 0.4, beat = 0.0, heart = 0.0, spin = 0.0
    private(set) var ribs = [Double](repeating: 0, count: 9)
    private(set) var toys = [Double](repeating: 0, count: XRayRecord.toys.count)
    private var toyV = [Double](repeating: 0, count: XRayRecord.toys.count), toyX: [Double?] = .init(repeating: nil, count: XRayRecord.toys.count)
    private var toyPV = [Double](repeating: 0, count: XRayRecord.toys.count)
    private(set) var lamps: [Lamp] = []
    private(set) var cord: [[SIMD2<Double>]] = []
    private(set) var spine = Spine()
    private(set) var films: [Film] = []
    var scenes = [Scene](repeating: Scene(), count: XRayFilm.allCases.count)
    var hoverVertebra = -1
    /// Another track comes (0.14.0): a beam runs along the spine. Behind it stands the new song, before it the end of the old one.
    struct Sweep { let bars: [Double], t: Double, duration: Double, began: Double; var heights: [Double], edge = 0.0, passed = 0.0
        var fraction: Double { duration > 0 ? XMath.clamp((t + passed) / duration) : 0 }
    }
    private(set) var sweep: Sweep?
    private var phase = 0.0, lampAt = 0.35, chasing = false, idle = 5.5, turn = 0

    init(record: Bool, spine: Bool) {
        hasRecord = record; hasSpine = spine
        for (q, w) in XRayRecord.swags.enumerated() {
            for i in 0..<w.6 {
                let k = lamps.count
                lamps.append(Lamp(swag: q, t: Double(i + 1) / Double(w.6 + 1), color: k % 3, next: 1 + Double(k * 7919 % 97) / 97 * 4))
            }
        }
        placeCord()
    }

    // MARK: Song

    /// One vertebra is four seconds. A short track still gets a spine, a long mix never gets more than 72 pieces.
    nonisolated static func vertebrae(duration: Double, limit: Int = 72) -> Int {
        let wanted = duration > 0 ? Int((duration / 4).rounded()) : 54
        return min(max(min(limit, 24), wanted), max(8, limit))
    }

    /// Peaks of a finished track all sit near the top. Spread them, so that a verse and a drop look and sound different here.
    nonisolated static func stretch(_ b: [Double]) -> [Double] {
        guard b.count > 8, let top = b.max(), top > 0 else { return b }
        let sorted = b.sorted(), low = min(sorted[b.count / 10] * 0.72, top * 0.7)
        return b.map { max(0.07, pow(max(0, ($0 - low) / (top - low)), 1.25)) }
    }

    /// Loudness per vertebra, the loudest one is 1. Unknown loudness gives an even, low spine.
    nonisolated static func heights(_ bars: [Double], _ n: Int) -> [Double] {
        guard bars.count > 1, n > 0 else { return .init(repeating: 0.3, count: max(0, n)) }
        let v = (0..<n).map { i -> Double in
            let a = Double(i) / Double(n) * Double(bars.count), b = Double(i + 1) / Double(n) * Double(bars.count)
            let lo = Int(a), hi = max(lo + 1, min(bars.count, Int(b.rounded(.up))))
            return bars[lo..<min(hi, bars.count)].reduce(0, +) / Double(min(hi, bars.count) - lo)
        }
        let top = v.max() ?? 1
        return top > 0 ? v.map { $0 / top } : .init(repeating: 0.3, count: n)
    }

    private func recount() {
        guard hasSpine else { return }
        spine.resize(fixedVertebrae ?? Self.vertebrae(duration: duration))
        target = Self.heights(bars, spine.n)
        if let s = sweep { sweep?.heights = Self.heights(s.bars, spine.n) }
        light(from: fraction, domino: false)
    }

    /// The old song is kept as it is now; to be called before the new one is told.
    func beginSweep() {
        guard motion != .still, duration > 0 else { sweep = nil; return }
        sweep = Sweep(bars: bars, t: t, duration: duration, began: now, heights: target)
    }
    /// The beam is at `edge` (0...1), `passed` seconds after it began; at the end only the new song is left.
    func sweep(to edge: Double, passed: Double) {
        guard let s = sweep else { return }
        let n = Double(spine.n)
        for j in 0..<spine.n where (Double(j) + 0.5) / n > s.edge && (Double(j) + 0.5) / n <= edge { spine.flash[j] = 1 }
        if edge >= 1 { sweep = nil } else { sweep?.edge = edge; sweep?.passed = passed }
        light(from: fraction, domino: false)
    }
    /// The song this vertebra belongs to is still the old one.
    private func old(_ j: Int) -> Sweep? { sweep.flatMap { (Double(j) + 0.5) / Double(max(1, spine.n)) > $0.edge ? $0 : nil } }

    var fraction: Double { duration > 0 ? XMath.clamp(t / duration) : 0 }

    func setBars(_ b: [Double]) {
        let b = Self.stretch(b)
        guard b != bars else { return }
        bars = b; ampAt = now
        if hasSpine { target = Self.heights(b, spine.n) }
    }

    /// Another track: the lit vertebrae go out one after another from the right.
    func newTrack() {
        t = 0; ampAt = now
        light(from: 1, domino: true)
    }

    func setDuration(_ d: Double) { if abs(d - duration) > 0.01 { duration = d; recount() } }
    func setLiked(_ l: Bool) { liked = l }
    func setPlaying(_ p: Bool) { if p != playing { playing = p; lampAt = now } }

    /// The player's report. A small difference is made up smoothly, a jump moves the place at once.
    func report(position p: Double) {
        let d = p - t
        if abs(d) > 0.7 { let from = fraction; t = p; light(from: from, domino: abs(d) > 2) }
        else { t += d * 0.2 }
    }
    /// The user drags along the spine.
    func scrub(to f: Double) {
        let from = fraction
        t = XMath.clamp(f) * max(0, duration - 0.05)
        light(from: from, domino: true)
    }
    /// A press on the spine: a wave runs along it.
    func strike(at f: Double, _ power: Double) {
        guard motion == .full, spine.n > 0 else { return }
        let j = min(spine.n - 1, Int(f * Double(spine.n)))
        for k in -2...2 where spine.vy.indices.contains(j + k) { spine.vy[j + k] += power * exp(-Double(k * k) / 1.6) }
    }

    /// Which vertebrae are on; after a jump they switch one by one, starting from where the song was.
    private func light(from: Double, domino: Bool) {
        let n = spine.n, k = fraction * Double(n)
        for j in 0..<n where spine.want[j] != (Double(j) < (old(j).map { $0.fraction * Double(n) } ?? k)) {
            spine.want[j].toggle()
            spine.at[j] = now + (domino && motion != .still && sweep == nil ? min(0.014, 0.3 / Double(n)) * abs(Double(j) - from * Double(n)) : 0)
        }
    }

    private func loudness(at t: Double) -> Double {
        guard bars.count > 1, duration > 0 else { return 0.4 }
        return Ambience.level(bars: bars, fraction: t / duration)
    }

    // MARK: Films

    private var filmsAt = 0.0
    private var filmSet: [XRayFilm] { XRayFilm.set(newYear: newYear) }

    /// Where the films hang, given their pictures (mockup units; the first one overlaps the record).
    nonisolated static func places(_ s: [XRayFilm]) -> [Double] {
        var x = 476.0
        let free = s.enumerated().map { i, f in defer { x += f.size.width + [30, -8, 16, 16][min(i, 3)] }; return x }
        // four wide pictures: all move together a little, so that the last one stays whole
        let over = max(0, (free.last ?? 0) + (s.last?.size.width ?? 0) - 1256)
        return free.enumerated().map { i, x in x - over * Double(i) / Double(max(1, s.count - 1)) }
    }

    /// The next tracks, nearest first. Films that stay move over, new ones drop in, played ones fly up.
    func setFilms(_ keys: [String]) {
        let set = filmSet
        if now - filmsAt < 1.5 { films = [] }              // the page is still finding out what comes next: hang them anew
        else if films.isEmpty { filmsAt = now }
        var used = films.filter { !$0.gone && keys.contains($0.key) }.map(\.scene)
        var order: [(String, XRayFilm)] = []
        for k in keys {
            if let f = films.first(where: { $0.key == k && !$0.gone && set.contains($0.scene) }) { order.append((k, f.scene)); continue }
            // the picture after the last one, that no other film shows now
            let start = order.last.flatMap { set.firstIndex(of: $0.1) }.map { $0 + 1 } ?? 0
            let s = (0..<set.count).map { set[(start + $0) % set.count] }.first { !used.contains($0) } ?? set[start % set.count]
            used.append(s); order.append((k, s))
        }
        let xs = Self.places(order.map(\.1)), first = films.isEmpty
        for i in films.indices where !order.contains(where: { $0.0 == films[i].key && $0.1 == films[i].scene }) { films[i].gone = true; films[i].ty = -300 }
        for (n, (k, s)) in order.enumerated() {
            if let i = films.firstIndex(where: { $0.key == k && $0.scene == s && !$0.gone }) { films[i].tx = xs[n]; continue }
            var f = Film(key: k, scene: s)
            f.x = xs[n]; f.tx = xs[n]
            if motion != .still { f.y = -300; f.wait = 0.12 + Double(first ? n + 1 : max(0, n - order.count + 2)) * 0.06 } else { f.op = 1 }
            films.append(f)
        }
    }

    func hoverFilm(_ key: String?) {
        for i in films.indices {
            let h = films[i].key == key && !films[i].gone
            if h != films[i].hover {
                films[i].hover = h
                if h, motion != .still { films[i].sway *= -1; films[i].v += films[i].sway * 1.1; gesture(films[i].scene) }
                if !h { films[i].press = 0 }
            }
        }
    }
    func pressFilm(_ key: String?) { for i in films.indices { films[i].press = films[i].key == key ? 1 : 0 } }

    func gesture(_ f: XRayFilm) {
        guard scenes[f.rawValue].g < 0 else { return }
        scenes[f.rawValue].g = 0; scenes[f.rawValue].pv += f.push
    }

    private func settlePoses() {
        for i in scenes.indices { scenes[i] = Scene() }
        for i in films.indices { films[i].a = 0; films[i].v = 0 }
    }

    // MARK: Time

    private func placeCord() {
        cord = XRayRecord.swags.enumerated().map { q, w in
            let a = XRayRecord.onBranch(w.0, w.1, w.2, angle: ribs[w.0]), b = XRayRecord.onBranch(w.3, w.4, w.5, angle: ribs[w.3]), h = 10 + Double(q) * 3.5
            func sag(_ t: Double) -> SIMD2<Double> { SIMD2(XMath.lerp(a.x, b.x, t), XMath.lerp(a.y, b.y, t) + h * 4 * t * (1 - t)) }
            for i in lamps.indices where lamps[i].swag == q { lamps[i].pos = sag(lamps[i].t) + SIMD2(0, 5) }
            return (0...16).map { sag(Double($0) / 16) }
        }
    }

    /// `song`: the song goes on too (not while a still picture is being settled).
    func step(_ dt: Double, song: Bool = true) {
        now += dt
        let still = motion == .still, TAU = Double.pi * 2, ease = XMath.ease
        if playing, song { t = duration > 0 ? min(duration, t + dt) : t + dt; light(from: 0, domino: false) }
        let L = loudness(at: t)
        loud += (L - loud) * ease(0.25, dt); slow += (L - slow) * ease(2.2, dt)
        chasing = slow > 0.66 ? true : slow < 0.58 ? false : chasing
        e += ((playing ? 1 : 0) - e) * ease(0.55, dt)
        if hasRecord { stepRecord(dt, still: still) }
        if hasSpine { stepSpine(dt, still: still) }
        if !films.isEmpty { stepFilms(dt, still: still, TAU: TAU) }
    }

    private func stepRecord(_ dt: Double, still: Bool) {
        let TAU = Double.pi * 2, ease = XMath.ease
        spin += dt * e * 3.49
        // breath: a wave runs down the branches, deeper when the music is louder
        phase += dt * TAU / 4.4 * e
        let depth = still ? 0 : XMath.rad(0.75 + 1.55 * slow) * e * (newYear ? 1 : 0.7)
        for i in 0..<9 { ribs[i] = depth * sin(phase - Double(i) * 0.24) * (1 - 0.035 * Double(i)) }
        // heart: two beats, then rest; a liked track keeps it beating
        let hp = t.truncatingRemainder(dividingBy: 0.96)
        let lub = exp(-pow((hp - 0.1) / 0.055, 2)) + 0.6 * exp(-pow((hp - 0.3) / 0.06, 2))
        beat += ((liked && !still ? lub * e : 0) - beat) * ease(0.03, dt)
        heart += ((liked ? 0.3 + 0.1 * e : 0) - heart) * ease(liked ? 0.12 : 0.3, dt)
        guard newYear else { return }
        for (k, o) in XRayRecord.toys.enumerated() {
            if still { toys[k] = 0; toyV[k] = 0; continue }
            let x = XRayRecord.onBranch(o.i, o.s, o.t, angle: ribs[o.i]).x
            let ax = (x - (toyX[k] ?? x)) / dt; toyX[k] = x
            let w = TAU / (1.02 + o.r * 0.09 + Double(k % 3) * 0.05)
            let pull = XMath.clamp(-(ax - toyPV[k]) * 0.006 * w, -0.4, 0.4); toyPV[k] = ax
            toyV[k] += (-w * w * sin(toys[k]) - 0.55 * toyV[k]) * dt + pull
            toyV[k] += sin(now * w * 0.97 + Double(o.i)) * dt * 1.1 * e * (0.35 + loud)
            toys[k] = XMath.clamp(toys[k] + toyV[k] * dt, -0.5, 0.5)
        }
        // garland: twinkles in the quiet parts, runs through its colours in the loud ones
        let n = lamps.count, st = Int(t / 0.96)
        for k in 0..<n {
            let on = playing ? now > lampAt + 0.05 + Double(k) * 0.03 : now < lampAt + Double(n - 1 - k) * 0.02
            var w = 0.0
            if on {
                if still { w = 0.8 } else if chasing { w = lamps[k].color == st % 3 ? 1 : 0.26 } else {
                    lamps[k].next -= dt
                    if lamps[k].next < 0 {
                        lamps[k].off = 0.28 + Double((k * 37 + st * 13) % 50) / 50 * 0.55
                        lamps[k].next = 1.3 + Double((k * 53 + st * 29) % 60) / 60 * 3.6
                    }
                    lamps[k].off -= dt
                    w = lamps[k].off > 0 ? 0.1 : 0.84
                }
            }
            lamps[k].b += (w - lamps[k].b) * ease(w > lamps[k].b ? 0.06 : still ? 0.4 : 0.2, dt)
        }
        placeCord()
    }

    private func stepSpine(_ dt: Double, still: Bool) {
        let n = spine.n, N = Double(max(1, n)), ease = XMath.ease
        guard n > 0, target.count == n else { return }
        let kUp = still ? 1 : ease(0.075, dt), kOn = ease(0.045, dt), kOff = ease(0.14, dt), kHov = ease(0.05, dt), fade = exp(-dt / 0.34)
        for j in 0..<n {
            if now > ampAt + Double(j) * 0.24 / N { spine.amp[j] += ((old(j).flatMap { $0.heights.count == n ? $0.heights[j] : nil } ?? target[j]) - spine.amp[j]) * kUp }
            if now >= spine.at[j] { spine.on[j] = spine.want[j] }
            let on = spine.on[j]
            if on, spine.lit[j] < 0.02, !still, now > 1 { spine.flash[j] = 1 }
            spine.lit[j] += ((on ? 1 : 0) - spine.lit[j]) * (still ? 1 : on ? kOn : kOff)
            if spine.lit[j] < 0.001 { spine.lit[j] = 0 }
            spine.flash[j] *= fade
            spine.hov[j] += ((j == hoverVertebra ? 1 : 0) - spine.hov[j]) * kHov
        }
        guard spine.vy.contains(where: { abs($0) > 0.01 }) || spine.y.contains(where: { abs($0) > 0.001 }) else { return }
        let h = dt / 4
        for _ in 0..<4 {
            for j in 0..<n {
                let a = j > 0 ? spine.y[j - 1] : 0, b = j + 1 < n ? spine.y[j + 1] : 0
                spine.vy[j] += (2200 * (a + b - 2 * spine.y[j]) - 150 * spine.y[j] - 7 * spine.vy[j]) * h
            }
            for j in 0..<n { spine.y[j] += spine.vy[j] * h }
        }
    }

    private func stepFilms(_ dt: Double, still: Bool, TAU: Double) {
        let ease = XMath.ease
        for i in scenes.indices {
            var s = scenes[i]; let was = s.g, kind = XRayFilm(rawValue: i)!
            if s.g >= 0 { s.g += dt; if s.g >= kind.duration { s.g = -1; s.cool = now + 0.9 } }
            s.pv += (-46 * s.pend - 2.2 * s.pv) * dt
            s.pend = still ? 0 : s.pend + s.pv * dt
            if kind == .skull, s.g > 0, s.g < 1.5 { s.pv += sin(s.g * TAU / 0.45) * dt * 7 }
            s.dirty = s.dirty || s.g >= 0 || was >= 0 || abs(s.pend) + abs(s.pv) > 0.0015
            scenes[i] = s
        }
        for i in films.indices {
            var o = films[i]
            if o.wait > 0 { o.wait -= dt; films[i] = o; continue }
            o.x += (o.tx - o.x) * (still ? 1 : ease(0.105, dt))
            o.y += (o.ty + o.press * 3 - o.y) * (still ? 1 : ease(o.gone ? 0.085 : 0.1, dt))
            if still { o.a = 0 } else {
                o.v += (-23 * o.a - 1.9 * o.v) * dt + XMath.clamp((o.x - (o.lx ?? o.x)) * 0.012, -0.5, 0.5)
                o.a += o.v * dt
            }
            o.lx = o.x
            o.hot += ((o.hover ? 1 : 0) - o.hot) * ease(0.07, dt)
            o.op += ((o.gone ? 0 : 1) - o.op) * (still ? 1 : ease(o.gone ? 0.05 : 0.12, dt))
            films[i] = o
            if o.hover, !still, scenes[o.scene.rawValue].g < 0, now > scenes[o.scene.rawValue].cool { gesture(o.scene) }
        }
        films.removeAll { $0.gone && $0.y < -285 }
        // now and then a film moves on its own
        guard playing, motion == .full, !films.contains(where: \.hover) else { return }
        idle -= dt
        if idle < 0 {
            let v = films.indices.filter { !films[$0].gone }
            if !v.isEmpty { let i = v[turn % v.count]; turn += 1; gesture(films[i].scene); films[i].v += 0.35 }
            idle = 6.5
        }
    }

    /// Brings everything to rest at once (a still picture, the first frame).
    func settle(_ seconds: Double = 3) { for _ in 0..<Int(seconds * 30) { step(1.0 / 30, song: false) } }

    // MARK: For the shaders

    /// Two numbers-of-four per vertebra (see `spineF`).
    func spineData() -> [SIMD4<Float>] {
        let s = spine, n = s.n, k = fraction * Double(n), still = motion == .still
        var o: [SIMD4<Float>] = []
        o.reserveCapacity(n * 2)
        for j in 0..<n {
            let tilt = ((j + 1 < n ? s.y[j + 1] : 0) - (j > 0 ? s.y[j - 1] : 0)) * 0.012
            o.append(SIMD4(Float(s.amp[j]), Float(s.lit[j]), Float(s.y[j]), Float(tilt)))
            let run = still || !newYear ? 1 : 1 + e * (0.1 * cos(.pi * 2 * (t / 2.88 - Double(j % 3) / 3)) - 0.07)
            let bright = (0.66 + 0.34 * e) * run * (Int(k) == j ? 0.92 + 0.3 * loud * e : 1)
            o.append(SIMD4(Float(s.flash[j]), newYear ? Float(j % 3) : 0, Float(s.hov[j]), Float(bright)))
        }
        return o
    }

    /// Something moves quickly: a film, a gesture, a struck spine, lamps coming on. Breath, twinkling and the mark do not need 60 frames.
    var quick: Bool {
        if sweep != nil || now < 1.5 || now < ampAt + 0.8 || now < lampAt + 1.3 { return true }
        if hoverVertebra >= 0 || hasRecord && spine.flash.contains(where: { $0 > 0.25 }) || spine.vy.contains(where: { abs($0) > 1.5 }) { return true }
        if scenes.contains(where: { $0.g >= 0 || abs($0.pv) > 0.05 }) { return true }
        return films.contains { $0.gone || $0.wait > 0 || $0.hover || abs($0.x - $0.tx) > 0.3 || abs($0.y - $0.ty) > 0.3 || abs($0.v) > 0.03 }
    }
    /// Nothing is on its way any more (the loop may sleep once the song is paused).
    var resting: Bool { !playing && e < 0.004 && !films.contains { $0.gone || $0.wait > 0 || abs($0.y - $0.ty) > 0.2 || $0.hover } }
}
