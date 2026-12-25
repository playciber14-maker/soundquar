import Foundation

/// What can go wrong when an own playlist is changed. The playlist stays as it was in every case but `lost`.
enum PlaylistError: LocalizedError, Equatable {
    case notYours, incomplete, full, noTitle, longTitle, lost(Int)

    var errorDescription: String? {
        switch self {
        case .notYours: return "Это не ваш плейлист."
        case .incomplete: return "SoundCloud отдал список не целиком. Плейлист не изменён, попробуйте ещё раз."
        case .full: return "В плейлисте уже \(PlaylistRules.maxTracks) треков, больше SoundCloud не разрешает."
        case .noTitle: return "Введите название."
        case .longTitle: return "Название длиннее \(PlaylistRules.maxTitle) знаков."
        case .lost(let n): return "SoundCloud сохранил плейлист без \(n) \(PlaylistRules.tracksWord(n)). Проверьте его на сайте."
        }
    }
}

/// The site's own limits (its public code, 2026-12-25) and the reading of a playlist before it is written.
enum PlaylistRules {
    static let maxTracks = 500
    static let maxTitle = 255

    /// "без 1 трека", "без 5 треков".
    static func tracksWord(_ n: Int) -> String { n % 10 == 1 && n % 100 != 11 ? "трека" : "треков" }

    static func title(_ raw: String) throws -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw PlaylistError.noTitle }
        guard t.utf16.count <= maxTitle else { throw PlaylistError.longTitle }
        return t
    }

    /// The numbers of ALL tracks of a playlist, in order. The site replaces the whole list when a track is added, so a list
    /// that is not surely whole (an entry without a number, fewer entries than `track_count` says) is an error, never a guess.
    static func wholeList(_ json: [String: Any], me: Int) throws -> [Int] {
        guard let owner = (json["user_id"] as? NSNumber)?.intValue ?? ((json["user"] as? [String: Any])?["id"] as? NSNumber)?.intValue
        else { throw PlaylistError.incomplete }
        guard owner == me else { throw PlaylistError.notYours }
        guard let raw = json["tracks"] as? [[String: Any]], let count = (json["track_count"] as? NSNumber)?.intValue
        else { throw PlaylistError.incomplete }
        let ids = raw.compactMap { ($0["id"] as? NSNumber)?.intValue }.filter { $0 > 0 }
        guard ids.count == raw.count, ids.count >= count, Set(ids).count == ids.count else { throw PlaylistError.incomplete }
        return ids
    }
}

/// Changes the user's own playlists: reads the whole list, puts the track at its end, writes it, reads it again and compares.
/// One change at a time. The site is behind closures, so the checks can use a pretend one.
@MainActor
final class PlaylistWriter {
    struct Site {
        var me: @MainActor () async throws -> Int
        var read: @MainActor (Int) async throws -> [String: Any]
        var create: @MainActor (_ title: String, _ isPrivate: Bool, _ tracks: [Int]) async throws -> [String: Any]
        var write: @MainActor (_ id: Int, _ tracks: [Int]) async throws -> Void
    }
    enum Added: Equatable { case added(count: Int), already }

    private let site: Site
    private let pause: UInt64
    private var last: Task<Void, Never>?

    /// `pause`: nanoseconds between the looks after a write (the site may show a change a little later).
    init(site: Site, pause: UInt64 = 700_000_000) { self.site = site; self.pause = pause }

    /// Runs `work` after everything asked for before it.
    private func inTurn<T>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let before = last
        let mine = Task { @MainActor () async throws -> T in
            await before?.value
            return try await work()
        }
        last = Task { _ = try? await mine.value }
        return try await mine.value
    }

    func add(track: Int, to playlist: Int) async throws -> Added {
        try await inTurn { [self] in
            let me = try await site.me()
            let old = try PlaylistRules.wholeList(try await site.read(playlist), me: me)
            if old.contains(track) { return .already }
            guard old.count < PlaylistRules.maxTracks else { throw PlaylistError.full }
            let new = old + [track]
            var refused: Error?
            do { try await site.write(playlist, new) } catch { refused = error }
            // what the site really has now: also after an error (the answer may have been lost on the way, not the change)
            var now: [Int]?
            for look in 0..<4 {
                if look > 0 { try? await Task.sleep(nanoseconds: pause) }
                guard let json = try? await site.read(playlist), let ids = try? PlaylistRules.wholeList(json, me: me) else { continue }
                now = ids
                if ids.contains(track) || refused != nil { break }
            }
            if let now, now.contains(track) {
                let gone = Set(old).subtracting(now).count
                if gone > 0 { throw PlaylistError.lost(gone) }
                return .added(count: now.count)
            }
            if let refused { throw refused }
            // the site took it, but did not show it yet
            return .added(count: new.count)
        }
    }

    /// Makes a playlist and returns it as the site answered.
    func create(title raw: String, isPrivate: Bool, tracks: [Int]) async throws -> PlaylistItem {
        let title = try PlaylistRules.title(raw)
        return try await inTurn { [self] in
            let json = try await site.create(title, isPrivate, tracks)
            guard var p = PlaylistItem(libraryItem: ["playlist": json]) else { throw SCApi.ApiError.badResponse }
            if p.ownerId == 0 { p.ownerId = try await site.me() }
            if p.trackCount == 0 { p.trackCount = tracks.count }
            return p
        }
    }
}

extension SCApi {
    /// The real site behind `PlaylistWriter`.
    func playlistSite() -> PlaylistWriter.Site {
        PlaylistWriter.Site(
            me: { try await self.myUserId() },
            read: { id in
                guard let json = try await self.get("/playlists/\(id)?representation=full") as? [String: Any] else { throw ApiError.badResponse }
                return json
            },
            create: { title, isPrivate, tracks in
                let answer = try await self.call("__sqNewPlaylist(title, isPrivate, ids)", ["title": title, "isPrivate": isPrivate, "ids": tracks])
                guard let json = answer as? [String: Any], json["id"] is NSNumber else { throw ApiError.badResponse }
                return json
            },
            write: { id, tracks in _ = try await self.call("__sqSetPlaylistTracks(id, ids)", ["id": id, "ids": tracks]) })
    }
}
