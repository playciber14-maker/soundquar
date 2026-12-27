import Foundation

/// A track as returned by SoundCloud's api-v2. Parsing is deliberately tolerant:
/// missing or oddly typed fields never crash, they just stay empty.
struct Track: Identifiable, Hashable, Codable {
    let id: Int
    var title: String
    var genre: String?          // free text typed by the uploader; often empty
    var tags: String
    var durationMs: Double
    var artworkURL: URL?
    var permalinkURL: URL?
    var playbackCount: Int
    var artist: String
    var artistAvatarURL: URL?
    var artistId: Int
    var createdAt: Date?
    var displayDate: Date?      // release date set by the artist (may lie in the future)
    var waveformURL: URL?       // JSON with the track's waveform (wave.sndcdn.com)
    var credit: String?         // the artist of the release; the page may belong to a label
    var fullMs: Double?         // the whole track; `durationMs` is 30 s when only a piece may be played
    var locked: Bool?           // true: SoundCloud's own player will have to play it (WidgetPage), so it is got ready in time

    init?(json: [String: Any]) {
        guard let id = (json["id"] as? NSNumber)?.intValue else { return nil }
        self.id = id
        title = json["title"] as? String ?? ""
        let g = (json["genre"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        genre = (g?.isEmpty ?? true) ? nil : g
        tags = json["tag_list"] as? String ?? ""
        durationMs = (json["duration"] as? NSNumber)?.doubleValue ?? 0
        artworkURL = (json["artwork_url"] as? String).flatMap(URL.init(string:))
        permalinkURL = (json["permalink_url"] as? String).flatMap(URL.init(string:))
        playbackCount = (json["playback_count"] as? NSNumber)?.intValue ?? 0
        let user = json["user"] as? [String: Any]
        artist = user?["username"] as? String ?? ""
        artistAvatarURL = (user?["avatar_url"] as? String).flatMap(URL.init(string:))
        artistId = (user?["id"] as? NSNumber)?.intValue ?? (json["user_id"] as? NSNumber)?.intValue ?? 0
        createdAt = SCDate.parse(json["created_at"] as? String)
        displayDate = SCDate.parse(json["display_date"] as? String)
        waveformURL = (json["waveform_url"] as? String).flatMap(URL.init(string:))
        let c = ((json["publisher_metadata"] as? [String: Any])?["artist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        credit = (c?.isEmpty ?? true) ? nil : c
        fullMs = (json["full_duration"] as? NSNumber)?.doubleValue
        locked = StreamPick.needsWidget(StreamPick.transcodings(of: json)) ? true : nil
    }

    /// Only a piece of it can be played (a Go+ track without the subscription).
    var isPiece: Bool { fullMs.map { $0 - durationMs > 2000 } ?? false }

    /// When the track came out: the artist's release date, unless it is missing or still in the future.
    func releaseDate(now: Date = Date()) -> Date? {
        if let d = displayDate, d <= now.addingTimeInterval(3600) { return d }
        return createdAt ?? displayDate
    }
}

struct LikedTrack {
    let track: Track
    let likedAt: Date?
}

struct HistoryEntry: Codable, Equatable, Identifiable {
    let track: Track
    let playedAt: Date
    var id: String { "\(track.id)-\(playedAt.timeIntervalSince1970)" }
}

/// Play history grouped by day for the History page: "Сегодня", "Вчера", then dates.
enum HistoryDays {
    struct Day: Identifiable, Equatable {
        let title: String
        let entries: [HistoryEntry]
        var id: String { title }
    }

    static func group(_ entries: [HistoryEntry], now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "d MMMM"
        let today = calendar.startOfDay(for: now)
        var order: [Date] = [], byDay: [Date: [HistoryEntry]] = [:]
        for e in entries.sorted(by: { $0.playedAt > $1.playedAt }) {
            let d = calendar.startOfDay(for: e.playedAt)
            if byDay[d] == nil { order.append(d) }
            byDay[d, default: []].append(e)
        }
        return order.map { d in
            let days = calendar.dateComponents([.day], from: d, to: today).day ?? 0
            let title = days == 0 ? "Сегодня" : days == 1 ? "Вчера" : f.string(from: d)
            return Day(title: title, entries: byDay[d] ?? [])
        }
    }
}

enum SCDate {
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()

    static func parse(_ s: String?) -> Date? {
        guard let s else { return nil }
        return iso.date(from: s) ?? isoPlain.date(from: s)
    }
}

struct UserProfile: Equatable, Codable {
    let id: Int
    let username: String
    let avatarURL: URL?
}

enum Artwork {
    /// The same picture whatever size suffix the address carries ("-large.", "-t300x300." …).
    static func base(_ url: URL?) -> String? {
        guard let s = url?.absoluteString else { return nil }
        return s.replacingOccurrences(of: #"-(large|t\d+x\d+|crop|original)\."#, with: "-.", options: .regularExpression)
    }

    /// SoundCloud images end in "-large.jpg" (100 px); other sizes are the same file with another suffix.
    static func sized(_ url: URL?, _ size: String = "t300x300") -> URL? {
        guard let url else { return nil }
        let s = url.absoluteString
        guard s.contains("-large.") else { return url }
        return URL(string: s.replacingOccurrences(of: "-large.", with: "-\(size)."))
    }
}

/// A playlist or album from /me/library/all (the item wraps it in a "playlist" key).
struct PlaylistItem: Identifiable, Hashable, Codable {
    let id: Int
    var title: String
    var trackCount: Int
    var artworkURL: URL?
    var permalinkURL: URL?
    var isAlbum: Bool
    var isPublic: Bool
    var ownerId: Int
    var ownerName: String

    init?(libraryItem item: [String: Any]) {
        guard let p = item["playlist"] as? [String: Any],
              let id = (p["id"] as? NSNumber)?.intValue else { return nil }
        self.id = id
        title = p["title"] as? String ?? ""
        trackCount = (p["track_count"] as? NSNumber)?.intValue ?? 0
        artworkURL = (p["artwork_url"] as? String).flatMap(URL.init(string:))
        permalinkURL = (p["permalink_url"] as? String).flatMap(URL.init(string:))
        isAlbum = (p["is_album"] as? Bool) ?? ((p["set_type"] as? String) == "album")
        isPublic = (p["public"] as? Bool) ?? true
        let owner = p["user"] as? [String: Any]
        ownerId = (p["user_id"] as? NSNumber)?.intValue ?? (owner?["id"] as? NSNumber)?.intValue ?? 0
        ownerName = owner?["username"] as? String ?? ""
    }
}

/// An artist the user follows.
struct Artist: Identifiable, Hashable, Codable {
    let id: Int
    var name: String
    var avatarURL: URL?
    var followers: Int
    var permalinkURL: URL?

    init?(json: [String: Any]) {
        guard let id = (json["id"] as? NSNumber)?.intValue else { return nil }
        self.id = id
        name = json["username"] as? String ?? ""
        avatarURL = (json["avatar_url"] as? String).flatMap(URL.init(string:))
        followers = (json["followers_count"] as? NSNumber)?.intValue ?? 0
        permalinkURL = (json["permalink_url"] as? String).flatMap(URL.init(string:))
    }
}

enum Compact {
    /// 999 -> "999", 10700 -> "10.7K", 6600000 -> "6.6M"
    static func format(_ n: Int) -> String {
        func trim(_ s: String) -> String { s.replacingOccurrences(of: ".0", with: "") }
        if n >= 1_000_000 { return trim(String(format: "%.1f", Double(n) / 1_000_000)) + "M" }
        if n >= 1_000 { return trim(String(format: "%.1f", Double(n) / 1_000)) + "K" }
        return "\(n)"
    }
}

enum Clock {
    /// 65 -> "1:05", 3725 -> "1:02:05"; anything invalid -> "0:00"
    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let t = Int(seconds)
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Picks a stand-in cover for a playlist without artwork from its tracks.
enum PlaylistCover {
    static func pick(_ tracks: [[String: Any]]) -> URL? {
        for t in tracks {
            if let s = t["artwork_url"] as? String, !s.isEmpty, let u = URL(string: s) { return u }
        }
        // No track has artwork: the first uploader's avatar, as the track cards already do.
        for t in tracks {
            if let s = (t["user"] as? [String: Any])?["avatar_url"] as? String, !s.isEmpty, let u = URL(string: s) { return u }
        }
        return nil
    }

    /// Ids of non-empty playlists without artwork, each once, at most `cap`.
    static func needing(_ items: [PlaylistItem], cap: Int) -> [Int] {
        var seen = Set<Int>()
        return items.filter { $0.artworkURL == nil && $0.trackCount > 0 && seen.insert($0.id).inserted }
            .prefix(cap).map(\.id)
    }
}

enum VolumeMath {
    /// A browser sound element cannot be louder than 1 (100%).
    static let maximum = 1.0
    /// Where the first launch with direct volume starts (about the loudness heard before).
    static let firstDirectVolume = 0.15
    static func clamp(_ v: Double) -> Double { v.isFinite ? min(maximum, max(0, v)) : 1 }
    /// What the sound element gets (the same rule as volume-hook.js): SoundQuar's value; the site's
    /// own volume is not taken into account any more.
    static func effective(site: Double, app: Double, muted: Bool) -> Double { muted ? 0 : clamp(app) }
    /// The user's volume with the sleep timer's fade on top.
    static func output(volume: Double, muted: Bool, gain: Double) -> Double { muted ? 0 : clamp(volume) * clamp(gain) }
    static func percent(_ v: Double) -> Int { Int((clamp(v) * 100).rounded()) }
    static func symbol(volume: Double, muted: Bool) -> String {
        if muted || volume == 0 { return "speaker.slash.fill" }
        return volume < 0.34 ? "speaker.wave.1.fill" : volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}
