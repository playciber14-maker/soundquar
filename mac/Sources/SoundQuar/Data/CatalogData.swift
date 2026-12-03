import Foundation

/// A playlist, album or SoundCloud-made playlist (chart, mix) shown in the Catalog.
/// Parsed from `/mixed-selections` items and from `/search/playlists|albums`.
struct CatalogPlaylist: Identifiable, Hashable, Codable {
    let id: String              // numeric id for playlists, urn for SoundCloud-made playlists
    var title: String
    var subtitle: String        // owner, or the short description of a SoundCloud-made playlist
    var artworkURL: URL?
    var permalinkURL: URL?
    var trackCount: Int
    var likes: Int
    var isAlbum: Bool
    var isSystem: Bool
    var genre: String?          // `short_title` of a genre chart ("Hip Hop", "R&B", …)
    var trackIds: [Int]         // SoundCloud-made playlists list their tracks as bare ids

    init?(json: [String: Any]) {
        let kind = json["kind"] as? String ?? ""
        isSystem = kind == "system-playlist"
        if isSystem {
            guard let urn = json["urn"] as? String, !urn.isEmpty else { return nil }
            id = urn
        } else {
            guard let n = (json["id"] as? NSNumber)?.intValue else { return nil }
            id = String(n)
        }
        title = json["title"] as? String ?? ""
        let owner = (json["user"] as? [String: Any])?["username"] as? String
        // A user's playlist: its author. A SoundCloud-made one: its short description.
        subtitle = owner ?? (isSystem ? (json["short_description"] as? String) ?? "" : "")
        let art = (json["calculated_artwork_url"] as? String) ?? (json["artwork_url"] as? String)
        artworkURL = art.flatMap(URL.init(string:))
        permalinkURL = (json["permalink_url"] as? String).flatMap(URL.init(string:))
        let tracks = json["tracks"] as? [[String: Any]] ?? []
        trackIds = tracks.compactMap { ($0["id"] as? NSNumber)?.intValue }
        trackCount = (json["track_count"] as? NSNumber)?.intValue ?? tracks.count
        likes = (json["likes_count"] as? NSNumber)?.intValue ?? 0
        isAlbum = (json["is_album"] as? Bool) ?? ((json["set_type"] as? String) == "album")
        let short = (json["short_title"] as? String)?.trimmingCharacters(in: .whitespaces)
        let isGenreChart = (json["urn"] as? String)?.contains("trending-by-genre") ?? false
        genre = isGenreChart ? ((short?.isEmpty ?? true) ? title : short) : nil
    }

    var isGenreChart: Bool { genre != nil }
}

/// One shelf of the Discover page ("Curated by SoundCloud", …).
struct CatalogSection: Identifiable, Hashable, Codable {
    let id: String
    var title: String
    var description: String
    var items: [CatalogPlaylist]
}

/// Parsing of `/mixed-selections`: genre charts are pulled out into their own list, every other
/// selection becomes a shelf in the site's order. Empty shelves are dropped.
enum CatalogParse {
    struct Result {
        var sections: [CatalogSection] = []
        var charts: [CatalogPlaylist] = []
    }

    static func mixedSelections(_ selections: [[String: Any]]) -> Result {
        var r = Result()
        var seenCharts = Set<String>()
        for (i, s) in selections.enumerated() {
            let raw = (s["items"] as? [String: Any])?["collection"] as? [[String: Any]] ?? []
            let items = raw.compactMap(CatalogPlaylist.init(json:))
            let charts = items.filter(\.isGenreChart)
            if !charts.isEmpty && charts.count == items.count {
                for c in charts where seenCharts.insert(c.id).inserted { r.charts.append(c) }
                continue
            }
            guard !items.isEmpty else { continue }
            let id = (s["urn"] as? String) ?? (s["id"] as? String) ?? "section-\(i)"
            r.sections.append(CatalogSection(id: id, title: s["title"] as? String ?? "",
                                             description: s["description"] as? String ?? "", items: items))
        }
        return r
    }
}

/// Links the user's genres (from the sound fingerprint) to the site's genre charts.
enum GenreCharts {
    /// When the site has no chart for a genre, the nearest one that it has (checked in order).
    private static let related: [String: [String]] = [
        "Drum & Bass": ["Dubstep", "Electronic"],
        "Phonk": ["Trap", "Hip-Hop & Rap"],
        "Drill": ["Hip-Hop & Rap", "Trap"],
        "Dance & EDM": ["Electronic", "House"],
        "Deep House": ["House", "Electronic"],
        "Techno": ["Electronic", "House"],
        "Lo-Fi": ["Downtempo", "Ambient"],
        "Hyperpop": ["Pop", "Electronic"],
        "Alternative Hip Hop": ["Hip-Hop & Rap"],
    ]

    /// The chart for `genre` and whether it is only a related one. "All Genres" is never a match.
    static func chart(for genre: String, in charts: [CatalogPlaylist]) -> (chart: CatalogPlaylist, related: Bool)? {
        func key(_ s: String?) -> String? { GenreStats.canonical(s)?.key }
        let usable = charts.filter { GenreStats.key($0.genre ?? "") != "allgenres" }
        guard let want = key(genre) else { return nil }
        if let c = usable.first(where: { key($0.genre) == want }) { return (c, false) }
        let display = GenreStats.canonical(genre)?.display ?? genre
        for alt in related[display] ?? [] {
            let k = key(alt)
            if let c = usable.first(where: { key($0.genre) == k }) { return (c, true) }
        }
        return nil
    }
}
