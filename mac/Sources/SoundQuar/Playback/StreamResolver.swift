import Foundation

/// One way to get a track's audio, as listed in `media.transcodings` of a track.
struct Transcoding: Equatable {
    var url: String
    var preset: String
    var proto: String           // "progressive", "hls", ...
    var mime: String
    var snipped: Bool           // a 30-second preview, not the full track
}

enum StreamError: LocalizedError, Equatable {
    case noMedia, noPlayableFormat, badAddress, refused

    var errorDescription: String? {
        switch self {
        case .noMedia: return "SoundCloud не дал адрес звука для этого трека."
        case .noPlayableFormat: return "Нет подходящего формата звука."
        case .badAddress: return "SoundCloud вернул неверный адрес потока."
        case .refused: return "Трек защищён, SoundCloud не дал его сыграть."
        }
    }
}

/// Finds the address of a track's stream (stage M2). It reads the track and asks for the address the same way the
/// site's own player does, through the logged-in page (`SCApi`): no token is read, kept or written by this class.
/// A full stream AVPlayer plays is taken first; with none, the 30-second preview (a Go+ track without the subscription).
/// A track with other formats only (encrypted ones, mostly) goes to SoundCloud's own embedded player (`WidgetPage`).
enum StreamPick {
    /// Lower is better. nil = AVPlayer cannot play it (Ogg/Opus, encrypted or unknown protocols). A preview counts only when
    /// nothing full is playable.
    static func rank(_ t: Transcoding) -> Int? {
        guard let r = formatRank(t) else { return nil }
        return t.snipped ? 100 + r : r
    }

    private static func formatRank(_ t: Transcoding) -> Int? {
        let mime = t.mime.lowercased()
        if mime.contains("ogg") || mime.contains("opus") { return nil }
        switch t.proto {
        case "progressive": return 0
        case "hls":
            switch t.preset {
            case "aac_160k": return 1
            case "mp3_1_0", "mp3_0_0": return 2
            case "aac_96k": return 3
            case "abr_sq": return 4
            default: return 5
            }
        default: return nil
        }
    }

    /// The best playable transcoding, or the reason there is none.
    static func choose(_ list: [Transcoding]) throws -> Transcoding {
        if list.isEmpty { throw StreamError.noMedia }
        if let best = list.compactMap({ t in rank(t).map { (t, $0) } }).min(by: { $0.1 < $1.1 })?.0 { return best }
        throw StreamError.noPlayableFormat
    }

    /// SoundCloud has the sound of this track, but in no format AVPlayer plays: its own embedded player has to take it.
    static func needsWidget(_ list: [Transcoding]) -> Bool { !list.isEmpty && !list.contains { rank($0) != nil } }

    /// Reads `media.transcodings` of a track's JSON.
    static func transcodings(of track: [String: Any]) -> [Transcoding] {
        let list = ((track["media"] as? [String: Any])?["transcodings"] as? [[String: Any]]) ?? []
        return list.compactMap { t in
            guard let url = t["url"] as? String else { return nil }
            let f = t["format"] as? [String: Any]
            return Transcoding(url: url, preset: t["preset"] as? String ?? "", proto: f?["protocol"] as? String ?? "",
                               mime: f?["mime_type"] as? String ?? "", snipped: (t["snipped"] as? Bool) ?? false)
        }
    }

    /// The transcoding address with the track's authorisation appended as the site does it.
    static func requestURL(_ t: Transcoding, authorization: String?) -> String {
        guard let a = authorization, !a.isEmpty, var c = URLComponents(string: t.url) else { return t.url }
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "track_authorization", value: a)]
        return c.string ?? t.url
    }
}

/// A stream address and whether it is only the 30-second preview.
struct StreamSource: Equatable {
    var url: URL
    var preview = false
}

@MainActor
final class StreamResolver {
    private let api: SCApi
    init(api: SCApi) { self.api = api }

    /// The stream of track `id`. Asked again for every try: the address is signed and can expire.
    func stream(trackId id: Int) async throws -> StreamSource {
        guard let track = try await api.get("/tracks/\(id)") as? [String: Any] else { throw SCApi.ApiError.badResponse }
        let list = StreamPick.transcodings(of: track)
        // what a listener without the subscription gets there is up to SoundCloud, as on any page
        if StreamPick.needsWidget(list) { return StreamSource(url: WidgetAddress.url(id), preview: list.allSatisfy(\.snipped)) }
        let pick = try StreamPick.choose(list)
        let target = StreamPick.requestURL(pick, authorization: track["track_authorization"] as? String)
        guard let reply = try await api.get(target) as? [String: Any],
              let s = reply["url"] as? String, let url = URL(string: s), url.scheme == "https",
              url.host?.hasSuffix("soundcloud.cloud") == true || url.host?.hasSuffix("sndcdn.com") == true || url.host?.hasSuffix("soundcloud.com") == true
        else { throw StreamError.badAddress }
        return StreamSource(url: url, preview: pick.snipped)
    }

    func streamURL(trackId id: Int) async throws -> URL { try await stream(trackId: id).url }
}
