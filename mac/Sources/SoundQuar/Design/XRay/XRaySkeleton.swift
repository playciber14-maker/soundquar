import Foundation
import simd

// The skeletons: which parts of the atlas are drawn, and where, for a pose. A gesture is a function of the seconds since it
// began; at 0 and after its end every bone is exactly where the still film has it. Units are the mockup's points.

enum XMath {
    static func clamp(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { max(a, min(b, v)) }
    static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = clamp((x - a) / (b - a)); return t * t * (3 - 2 * t) }
    /// Share of the way covered in `dt` when following a target with time constant `k`.
    static func ease(_ k: Double, _ dt: Double) -> Double { 1 - exp(-dt / k) }
    static func rad(_ d: Double) -> Double { d * .pi / 180 }
    static func out(_ t: Double) -> Double { 1 - pow(1 - clamp(t), 4) }
    static func inOut(_ t: Double) -> Double { let u = clamp(t); return u < 0.5 ? 8 * pow(u, 4) : 1 - pow(-2 * u + 2, 4) / 2 }
}

/// One bone in the GPU's layout (struct Part in the shaders).
struct XRayPart {
    var rect: SIMD4<Float>, aff: SIMD4<Float>
    var t: SIMD2<Float>, off: SIMD2<Float>, piv: SIMD2<Float>, k: SIMD2<Float>
}

/// Collects the bones of one picture.
struct XRayPose {
    let atlas: [String: XRayEngine.Part]
    private(set) var parts: [XRayPart] = []
    var zoom = 1.0, shift = SIMD2<Double>(0, 0)

    /// Names that are not in the atlas (self-test).
    nonisolated(unsafe) static var missing: Set<String> = []
    init(_ atlas: [String: XRayEngine.Part]) { self.atlas = atlas }

    func piv(_ n: String) -> SIMD2<Double> { atlas[n].map { SIMD2(Double($0.piv.x), Double($0.piv.y)) } ?? SIMD2(0, 0) }

    /// Puts part `n` with its pivot at (x, y), turned by `rot`, scaled by (sx, sy) along the axis `ax`. Returns its matrix.
    @discardableResult
    mutating func part(_ n: String, _ x: Double, _ y: Double, _ rot: Double = 0, sx: Double = 1, sy: Double = 1, ax: Double = 0,
                       mul: Double = 1, heart: Double = 0, m: SIMD4<Double>? = nil) -> SIMD4<Double> {
        guard let r = atlas[n] else { Self.missing.insert(n); return SIMD4(1, 0, 0, 1) }
        let M: SIMD4<Double>
        if let m { M = m } else {                       // R(rot) · R(ax) · scale(sx, sy) · R(-ax)
            let C = cos(rot), S = sin(rot), ca = cos(ax), sa = sin(ax)
            let e = ca * ca * sx + sa * sa * sy, f = ca * sa * (sx - sy), h = sa * sa * sx + ca * ca * sy
            M = SIMD4(C * e - S * f, C * f - S * h, S * e + C * f, S * f + C * h)
        }
        parts.append(XRayPart(rect: r.rect, aff: SIMD4<Float>(M), t: [Float(x), Float(y)], off: r.off, piv: r.piv, k: [Float(mul), Float(heart)]))
        return M
    }
    mutating func still(_ n: String) { let p = piv(n); part(n, p.x, p.y) }

    /// A finger: every bone hangs on the one before; a bent bone is drawn shorter and denser, as a real film shows it.
    mutating func chain(_ names: [String], _ deg: [Double], _ lean: Double) {
        let f = names.map(piv)
        var M: SIMD4<Double>?, P = f[0]
        for (i, n) in names.enumerated() {
            let nx = i + 1 < f.count ? f[i + 1] : f[i] * 2 - f[i - 1]
            let ax = atan2(nx.y - f[i].y, nx.x - f[i].x)
            if let M { let d = f[i] - f[i - 1]; P = SIMD2(P.x + M.x * d.x + M.y * d.y, P.y + M.z * d.x + M.w * d.y) }
            let c = cos(XMath.rad(deg[i]))
            M = part(n, P.x, P.y, lean * (1 + Double(i) * 0.35), sx: c, ax: ax, mul: min(1 / c, 1.9))
        }
    }
}

/// The films that hang over the table.
enum XRayFilm: Int, CaseIterable {
    case hand, skate, skull, teeth, knee

    /// What hangs there in and out of the New Year season (without the skate: a foot in a shoe has no reason in July).
    static func set(newYear: Bool) -> [XRayFilm] { newYear ? [.hand, .skate, .skull, .teeth, .knee] : [.hand, .knee, .skull, .teeth] }

    var size: CGSize {
        switch self {
        case .hand: return CGSize(width: 188, height: 246)
        case .skate, .knee: return CGSize(width: 160, height: 232)
        case .skull: return CGSize(width: 178, height: 232)
        case .teeth: return CGSize(width: 256, height: 160)
        }
    }
    func gain(newYear: Bool) -> Double {
        switch self {
        case .hand: return 0.21
        case .skate, .knee: return 0.125
        case .skull: return newYear ? 0.105 : 0.13
        case .teeth: return 0.17
        }
    }
    /// Length of its gesture, seconds.
    var duration: Double { [2.5, 2.5, 1.9, 1.7, 1.8][rawValue] }
    /// How crooked it hangs, degrees.
    var tilt: Double { [3.2, -1.6, 1.4, -2.2, 1.8][rawValue] }
    /// The push its toy gets when the gesture starts.
    var push: Double { [1.5, 0, 1.6, 0.6, 1.6][rawValue] }

    private static func bump(_ p: Double, _ a: Double, _ up: Double, _ hold: Double, _ down: Double) -> Double {
        p < a ? 0 : p < a + up ? XMath.inOut((p - a) / up) : p < a + up + hold ? 1 : 1 - XMath.inOut((p - a - up - hold) / down)
    }
    private static func turn(_ v: SIMD2<Double>, about o: SIMD2<Double>, _ a: Double) -> SIMD2<Double> {
        let d = v - o; return SIMD2(o.x + cos(a) * d.x - sin(a) * d.y, o.y + sin(a) * d.x + cos(a) * d.y)
    }

    /// The bones `p` seconds into the gesture; `pend` is the swing of the toy.
    func pose(_ atlas: [String: XRayEngine.Part], _ p: Double, pend: Double, newYear: Bool) -> XRayPose {
        var o = XRayPose(atlas)
        let TAU = Double.pi * 2, rad = XMath.rad
        switch self {
        case .hand:                                          // the fingers close and open
            o.still("palm")
            for j in 0..<4 {
                let g = Self.bump(p, 0.05 + Double(j) * 0.085, 0.42, 0.62, 0.5)
                o.chain(["f\(j)a", "f\(j)b", "f\(j)c"], [34 * g, 57 * g, 70 * g], rad([9.0, 3, -3, -9][j]) * g)
            }
            let g = Self.bump(p, 0.3, 0.45, 0.45, 0.5)
            o.chain(["ta", "tb"], [18 * g, 34 * g], rad(15) * g)
            if newYear { let b = o.piv("handBall"); o.part("handBall", b.x, b.y, pend) }
        case .skate:                                         // a push on the ice
            let e = Self.bump(p, 0, 0.35, 1.3, 0.7)
            let a = rad(3) * sin(p * TAU / 1.25) * e, b = rad(-7.5) * sin(p * TAU / 1.25 - 1) * e, hip = SIMD2<Double>(96, -120)
            let s = Self.turn(o.piv("shin"), about: hip, a), f = Self.turn(o.piv("foot"), about: hip, a)
            o.part("shin", s.x, s.y, a); o.part("foot", f.x, f.y, a + b)
        case .skull:                                         // laughs with its jaw
            let q = p - 0.12, open = q <= 0 || q > 1.35 ? 0 : pow(abs(sin(q * .pi / 0.45)), 0.8)
            let e = Self.bump(p, 0, 0.25, 1.1, 0.5), t = rad(3.2) * sin(p * TAU / 0.9) * e, n = o.piv("neck")
            if !newYear { o.zoom = 1.2913; o.shift = SIMD2(-25.3, -111.5) }        // no antlers: the skull fills the film
            func at(_ v: SIMD2<Double>) -> SIMD2<Double> { let r = Self.turn(v, about: n, t); return SIMD2(r.x, r.y - open * 1.6) }
            o.still("neck")
            let c = at(o.piv("cran")), j = at(o.piv("jaw"))
            o.part("cran", c.x, c.y, t)
            o.part("jaw", j.x - sin(t) * open * 9.5, j.y + open * 9.5, t, sy: 1 - open * 0.03)
            if newYear { let h = at(o.piv("horns")); o.part("horns", h.x, h.y, t + pend * 0.5) }
        case .teeth:                                         // two bites
            func one(_ u: Double) -> Double {
                u < 0 || u > 0.6 ? 0 : u < 0.3 ? XMath.inOut(u / 0.3) : u < 0.4 ? XMath.lerp(1, -0.62, XMath.out((u - 0.3) / 0.1))
                    : XMath.lerp(-0.62, 0, XMath.inOut((u - 0.4) / 0.2))
            }
            let b = one(p - 0.05) + one(p - 0.7)
            o.still("jawUp")
            let j = o.piv("jawLow"); o.part("jawLow", j.x, j.y + b * 9.5, rad(0.7) * b)
            if newYear { let c = o.piv("cane"); o.part("cane", c.x, c.y + min(0, b) * 2, pend * 0.16) }
        case .knee:                                          // the hammer test
            let k = p < 0.12 ? 0 : exp(-(p - 0.12) * 2.3) * sin((p - 0.12) * TAU / 0.62) * XMath.smooth(1.8, 1.3, p)
            o.still("femur")
            let pt = o.piv("patella"), t = o.piv("tibia")
            o.part("patella", pt.x, pt.y - abs(k) * 6)
            o.part("tibia", t.x, t.y, rad(-7) * k)
            if newYear { let b = Self.turn(o.piv("kneeBell"), about: t, rad(-7) * k); o.part("kneeBell", b.x, b.y, pend * 0.6) }
        }
        return o
    }
}

/// The record: in season a fir tree of ribs with toys and a garland, otherwise a chest. 480×480.
enum XRayRecord {
    static let unit = 4.8                                    // the tree is described in hundredths of the record

    /// The right or left (`side` ±1) branch `i` as 17 points.
    static func branch(_ i: Int, _ side: Double) -> [SIMD2<Double>] {
        let I = Double(i), y0 = 16 + I * 6.3, W = 7.5 + I * 3.65, dr = 5.5 + I * 1.25, q0 = sin(Double.pi / 2 * 0.94)
        return (0...16).map { q -> SIMD2<Double> in
            let t = Double(q) / 16
            let reach: Double = 2.5 + (W - 2.5) * sin(t * .pi / 2 * 0.94) / q0
            let rise: Double = (1.2 + I * 0.12) * sin(t * .pi * 0.62), tip: Double = 2.2 * XMath.smooth(0.76, 1, t)
            return SIMD2(50 + side * reach, y0 - rise + dr * pow(t, 1.7) - tip)
        }
    }
    private static let branches: [[SIMD2<Double>]] = (0..<9).flatMap { [branch($0, -1), branch($0, 1)] }

    /// A point on a branch turned by `angle` (its breathing), in the record's points.
    static func onBranch(_ i: Int, _ side: Double, _ t: Double, angle: Double) -> SIMD2<Double> {
        let R = branches[i * 2 + (side > 0 ? 1 : 0)], a = t * 16, k = min(15, Int(a)), u = a - Double(k)
        let p = R[k] + (R[k + 1] - R[k]) * u, g = -side * angle, d = p - R[0]
        return SIMD2(R[0].x + cos(g) * d.x - sin(g) * d.y, R[0].y + sin(g) * d.x + cos(g) * d.y) * unit
    }

    struct Toy { let i: Int, s: Double, t: Double, r: Double, name: String }
    static let toys: [Toy] = [(2, -1, 0.93, 2.3, "ball"), (3, 1, 0.9, 2.5, "bell"), (4, -1, 0.62, 2.5, "ball"), (5, 1, 0.95, 2.8, "ball"),
                              (5, -1, 0.96, 2.7, "bell"), (6, 1, 0.55, 2.9, "ballB"), (7, -1, 0.66, 3.2, "ballB"), (8, -1, 0.96, 3, "ballB"),
                              (8, 1, 0.9, 3, "bell"), (8, 1, 0.42, 3, "ballB")].map { Toy(i: $0.0, s: $0.1, t: $0.2, r: $0.3, name: $0.4) }
    /// The garland: from one branch end to another, with this many lamps.
    static let swags: [(Int, Double, Double, Int, Double, Double, Int)] =
        [(1, -1, 1, 2, 1, 1, 2), (2, 1, 1, 4, -1, 1, 3), (4, -1, 1, 5, 1, 0.98, 4), (5, 1, 0.98, 7, -1, 1, 4), (7, -1, 1, 8, 1, 1, 5)]

    /// `ribs`: the angle of every branch, `toys`: the swing of every toy, `beat` 0...1: the heart.
    static func pose(_ atlas: [String: XRayEngine.Part], ribs: [Double], toys swing: [Double], beat h: Double, newYear: Bool) -> XRayPose {
        var o = XRayPose(atlas)
        o.still(newYear ? "treeBase" : "cageBase")
        let p = o.piv("heart")
        o.part("heart", p.x, p.y, 0, sx: 1 + h * 0.085, sy: 1 + h * 0.085, mul: 1 + h * 0.3, heart: 1)
        for i in 0..<(newYear ? 9 : 10) {
            let n = newYear ? "rib\(i)" : "cage\(i)", r = o.piv(n), g = ribs[min(i, 8)], c = cos(g), s = sin(g)
            o.part(n, r.x, r.y, -g)
            o.part(n, 480 - r.x, r.y, m: SIMD4(-c, -s, -s, c))
        }
        if newYear {
            for (k, q) in toys.enumerated() {
                let at = onBranch(q.i, q.s, q.t, angle: ribs[q.i]), z = q.r / 3.2
                o.part(q.name, at.x, at.y, swing[k], sx: z, sy: z)
            }
        }
        return o
    }
}
