import Foundation

/// The equalizer's rules (0.16.0): ten bands, the ready presets, the curve. No player inside, so they can be tested.
/// The Windows version has the same rules (app/src/lib/equalizer.ts, native-engine/src/eq.rs); scripts/eq-cases.json checks both.
///
/// Neighbouring bands reach into each other, so three sliders at +5 would add up to more than 5. `solve` finds band strengths
/// with which the curve passes through every slider: a slider means what it shows.
enum Equalizer {
    /// Hz, an octave apart.
    static let bands: [Double] = [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let labels = ["31", "62", "125", "250", "500", "1к", "2к", "4к", "8к", "16к"]
    /// A slider goes from -12 to +12 dB in steps of a half.
    static let most = 12.0
    static let step = 0.5

    struct Preset: Equatable { let key: String; let name: String; let gains: [Double] }
    static let ready: [Preset] = [
        Preset(key: "flat", name: "Ровно", gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(key: "bass", name: "Больше баса", gains: [5, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        Preset(key: "trap", name: "Трэп", gains: [5, 5, 3, 0, -1, 0, 1, 2, 2, 2]),
        Preset(key: "electro", name: "Электроника", gains: [4, 4, 2, 0, -1, 0, 1, 2, 3, 3]),
        Preset(key: "rock", name: "Рок", gains: [3, 3, 2, 0, -1, 0, 1, 3, 3, 2]),
        Preset(key: "live", name: "Живые инструменты", gains: [1, 2, 2, 1, 0, 1, 1, 2, 2, 1]),
        Preset(key: "voice", name: "Голос", gains: [-5, -4, -2, 0, 2, 3, 3, 2, 0, -1]),
        Preset(key: "soft", name: "Мягко", gains: [0, 1, 1, 1, 0, -1, -2, -3, -4, -5]),
        Preset(key: "quiet", name: "Тихо играет", gains: [5, 4, 2, 0, 0, 0, 0, 1, 3, 4]),
    ]

    /// One filter of the second order (RBJ's cookbook), already divided by a0.
    struct Section: Equatable { var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0 }

    /// The filter of band `i` with strength `g` dB at a sample rate: shelves at both ends, peaks between them.
    static func section(_ i: Int, _ g: Double, rate: Double) -> Section {
        let A = pow(10, g / 40)
        if i > 0, i < bands.count - 1 {
            let w = 2 * .pi * bands[i] / rate, a = sin(w) / (2 * 1.41), c = cos(w), n = 1 + a / A
            return Section(b0: (1 + a * A) / n, b1: -2 * c / n, b2: (1 - a * A) / n, a1: -2 * c / n, a2: (1 - a / A) / n)
        }
        let low = i == 0, w = 2 * .pi * bands[i] * (low ? 1.6 : 0.62) / rate
        let c = cos(w), s = 2 * A.squareRoot() * sin(w) / 2 * 2.0.squareRoot(), k = low ? 1.0 : -1.0
        let n = (A + 1) + k * (A - 1) * c + s
        return Section(b0: A * ((A + 1) - k * (A - 1) * c + s) / n, b1: 2 * k * A * ((A - 1) - k * (A + 1) * c) / n,
                       b2: A * ((A + 1) - k * (A - 1) * c - s) / n, a1: -2 * k * ((A - 1) + k * (A + 1) * c) / n,
                       a2: ((A + 1) + k * (A - 1) * c - s) / n)
    }

    /// How much one filter lifts frequency `f`, in dB.
    static func lift(_ s: Section, at f: Double, rate: Double) -> Double {
        let w = 2 * .pi * f / rate, c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        func size(_ x: Double, _ y: Double, _ z: Double) -> Double {
            let re = x + y * c1 + z * c2, im = y * s1 + z * s2
            return re * re + im * im
        }
        return 10 * log10(size(s.b0, s.b1, s.b2) / size(1, s.a1, s.a2))
    }

    /// The whole curve at `f`, for band strengths from `solve`.
    static func lift(_ strengths: [Double], at f: Double, rate: Double = 44100) -> Double {
        strengths.indices.reduce(0) { $0 + lift(section($1, strengths[$1], rate: rate), at: f, rate: rate) }
    }

    /// Band strengths with which the curve passes through `gains`.
    static func solve(_ gains: [Double]) -> [Double] {
        if gains.allSatisfy({ $0 == 0 }) { return gains }
        var x = gains
        for _ in 0..<24 {
            let all = x.indices.map { section($0, x[$0], rate: 44100) }
            let off = bands.indices.map { i in gains[i] - all.reduce(0) { $0 + lift($1, at: bands[i], rate: 44100) } }
            for i in x.indices { x[i] = min(18, max(-18, x[i] + 0.7 * off[i])) }
        }
        return x
    }

    /// 20 Hz ... 20 kHz, 24 places an octave: where the curve is looked at (its top, its drawing).
    static let grid: [Double] = (0...240).map { 20 * pow(1000, Double($0) / 240) }

    /// How much quieter everything becomes (dB, not below 0): songs are recorded at the very limit, so what is lifted above it
    /// would crackle. It is the height of the curve's highest place.
    static func quieter(_ strengths: [Double]) -> Double {
        if strengths.allSatisfy({ $0 == 0 }) { return 0 }
        let all = strengths.indices.map { section($0, strengths[$0], rate: 44100) }
        return max(0, grid.reduce(0) { top, f in max(top, all.reduce(0) { $0 + lift($1, at: f, rate: 44100) }) })
    }

    /// A slider's value: inside its limits, on a step; nonsense is 0.
    static func tidy(_ g: Double) -> Double {
        g.isFinite ? min(most, max(-most, (g / step).rounded() * step)) + 0 : 0
    }
    static func tidy(_ g: [Double]) -> [Double]? { g.count == bands.count ? g.map { tidy($0) } : nil }

    // MARK: Names of the user's own presets

    static let nameLength = 30
    static let ownMost = 20

    /// A name as it is kept: one line, no spaces at the ends, at most 30 letters, not one that is already there.
    static func name(_ raw: String, taken: [String]) -> String {
        let words = raw.unicodeScalars.split { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }.map(String.init)
        let base = String(words.joined(separator: " ").prefix(nameLength)).trimmingCharacters(in: .whitespaces)
        let wanted = base.isEmpty ? "Мой набор" : base
        let used = Set((taken + ready.map(\.name)).map { $0.lowercased() })
        if !used.contains(wanted.lowercased()) { return wanted }
        for n in 2... {
            let tail = " \(n)", s = String(wanted.prefix(nameLength - tail.count)).trimmingCharacters(in: .whitespaces) + tail
            if !used.contains(s.lowercased()) { return s }
        }
        return wanted
    }
}
