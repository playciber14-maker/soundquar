import Foundation

struct GenreShare: Identifiable, Equatable, Codable {
    let name: String
    let count: Int
    let percent: Int          // whole percent; all shares of one fingerprint add up to exactly 100
    let isOther: Bool
    var id: String { name }
}

struct GenreFingerprint: Equatable, Codable {
    let shares: [GenreShare]
    let totalTracks: Int      // tracks that were looked at
    let unspecified: Int      // tracks with an empty or meaningless genre
}

/// Turns the free-text `genre` field of tracks into a short list of genres with percentages.
enum GenreStats {
    static let otherName = "Другое"

    /// Canonical names for common spellings. Keys come from `key(_:)`.
    private static let aliases: [String: String] = {
        var m: [String: String] = [:]
        func add(_ name: String, _ keys: [String]) { keys.forEach { m[$0] = name } }
        add("Hip-Hop & Rap", ["hiphopandrap", "hiphop", "rap", "hiphopandrnb", "hiphopandtrap", "russianrap", "hiphoprap"])
        add("Drum & Bass", ["drumandbass", "drumnbass", "dnb", "drumbass", "dandb"])
        add("Electronic", ["electronic", "electro", "electronica", "electronicmusic"])
        add("R&B & Soul", ["randb", "randbandsoul", "rnb", "rnbandsoul", "rbsoul", "soul"])
        add("Pop", ["pop", "popmusic"])
        add("Trap", ["trap"])
        add("Phonk", ["phonk", "drillphonk"])
        add("Dance & EDM", ["danceandedm", "edm", "dance", "danceedm"])
        add("House", ["house"])
        add("Deep House", ["deephouse"])
        add("Techno", ["techno"])
        add("Lo-Fi", ["lofi", "lofihiphop"])
        add("Rock", ["rock"])
        add("Alternative Rock", ["alternativerock", "altrock"])
        add("Indie", ["indie", "indierock", "indiepop"])
        add("Metal", ["metal"])
        add("Hyperpop", ["hyperpop"])
        add("Drill", ["drill"])
        add("Ambient", ["ambient"])
        add("Speech", ["speech", "spokenword"])
        return m
    }()

    /// Genres that tell us nothing.
    private static let unspecifiedKeys: Set<String> = [
        "none", "other", "others", "unknown", "genre", "genres", "music", "misc", "miscellaneous",
        "various", "unspecified", "na", "nogenre", "untitled", "default", "mix",
        "другое", "разное", "все", "музыка", "жанр",
    ]

    /// Lower-case letters and digits only, with "&" read as "and", so spellings compare equal.
    static func key(_ raw: String) -> String {
        let s = raw.lowercased().replacingOccurrences(of: "&", with: "and")
        return String(s.unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) })
    }

    private static func tidy(_ raw: String) -> String {
        raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// `nil` means "no usable genre".
    static func canonical(_ raw: String?) -> (key: String, display: String)? {
        guard let raw else { return nil }
        let t = tidy(raw)
        let k = key(t)
        if k.count < 2 || unspecifiedKeys.contains(k) { return nil }
        if k.allSatisfy({ $0.isNumber }) { return nil }
        // Group by the canonical NAME, so "hiphop", "rap" and "Hip-Hop & Rap" become one genre.
        let display = aliases[k] ?? t
        return (key(display), display)
    }

    /// Whole percents that add up to exactly 100 (largest-remainder method).
    static func percentages(counts: [Int]) -> [Int] {
        let total = counts.reduce(0, +)
        guard total > 0 else { return counts.map { _ in 0 } }
        var result = counts.map { $0 * 100 / total }
        var left = 100 - result.reduce(0, +)
        let order = counts.indices.sorted { a, b in
            let ra = counts[a] * 100 % total, rb = counts[b] * 100 % total
            if ra != rb { return ra > rb }
            if counts[a] != counts[b] { return counts[a] > counts[b] }
            return a < b
        }
        for i in order where left > 0 { result[i] += 1; left -= 1 }
        return result
    }

    /// - Parameters:
    ///   - top: how many named genres are shown separately.
    ///   - includeUnspecified: when true, tracks without a usable genre go into "Другое" together
    ///     with genres beyond `top`; when false they are left out of the percentages.
    static func fingerprint(tracks: [Track], top: Int = 5, includeUnspecified: Bool = true) -> GenreFingerprint {
        var counts: [String: Int] = [:]
        var spellings: [String: [String: Int]] = [:]
        var unspecified = 0
        for t in tracks {
            guard let c = canonical(t.genre) else { unspecified += 1; continue }
            counts[c.key, default: 0] += 1
            spellings[c.key, default: [:]][c.display, default: 0] += 1
        }

        func name(for k: String) -> String {
            let options = spellings[k] ?? [:]
            return options.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.first?.key ?? k
        }
        let ranked = counts.map { (name: name(for: $0.key), count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }

        let head = Array(ranked.prefix(max(top, 0)))
        let tail = ranked.dropFirst(head.count)
        let otherCount = tail.reduce(0) { $0 + $1.count } + (includeUnspecified ? unspecified : 0)

        var rows = head.map { (name: $0.name, count: $0.count, other: false) }
        if otherCount > 0 { rows.append((name: otherName, count: otherCount, other: true)) }

        let pct = percentages(counts: rows.map(\.count))
        let shares = rows.enumerated().map {
            GenreShare(name: $0.element.name, count: $0.element.count, percent: pct[$0.offset], isOther: $0.element.other)
        }
        return GenreFingerprint(shares: shares, totalTracks: tracks.count, unspecified: unspecified)
    }
}
