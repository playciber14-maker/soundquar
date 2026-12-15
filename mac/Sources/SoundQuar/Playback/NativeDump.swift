import AppKit
import Foundation

/// Windows engine step E0 (`SoundQuar --native-dump auto|<track link> <folder>`): saves a small sample of a track's HLS stream
/// so the format can be studied offline (container, codec profile, segment length). Read only: it reads the track through the
/// logged-in page like every other page, then downloads the playlist and the first few segments with a plain session that has
/// NO cookies and NO authorisation (this also shows whether the CDN needs any). Signed stream addresses are kept in memory
/// only: the saved playlist has every query string cut off, the report holds host names, status codes and header names, no tokens.
@MainActor
enum NativeDump {
    static func run(arg: String, folder: String, api: SCApi) async {
        let dir = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var out = ["native-dump \(Date())"]
        func note(_ s: String) { out.append(s); try? out.joined(separator: "\n").write(to: dir.appendingPathComponent("dump-report.txt"), atomically: true, encoding: .utf8) }
        defer { note("end"); NSApp.terminate(nil) }

        // 1. the track: the given link, or the first liked track that is a full (not Go+ preview) track
        var track: [String: Any]?
        if arg == "auto" {
            let ids = ((try? await api.get("/me/track_likes/ids?limit=40&linked_partitioning=1") as? [String: Any])?["collection"] as? [Any]) ?? []
            for case let n as NSNumber in ids {
                guard let t = try? await api.get("/tracks/\(n.intValue)") as? [String: Any] else { continue }
                let pol = (t["policy"] as? String) ?? "-"
                let list = StreamPick.transcodings(of: t)
                if (pol == "ALLOW" || pol == "MONETIZE"), list.contains(where: { $0.proto == "hls" && !$0.snipped }) { track = t; break }
            }
        } else {
            let enc = arg.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? arg
            track = try? await api.get("/resolve?url=\(enc)") as? [String: Any]
        }
        guard let track else { note("no track found"); return }
        note("track id=\((track["id"] as? NSNumber)?.intValue ?? -1) policy=\(track["policy"] as? String ?? "-") duration_ms=\((track["duration"] as? NSNumber)?.intValue ?? 0)")
        let auth = track["track_authorization"] as? String
        let list = StreamPick.transcodings(of: track)
        for t in list { note("transcoding preset=\(t.preset) protocol=\(t.proto) mime=\(t.mime) snipped=\(t.snipped)") }

        // 2. every full HLS transcoding: address (through the page), then playlist and segments WITHOUT cookies
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.timeoutIntervalForRequest = 20
        let plain = URLSession(configuration: cfg)
        for t in list where t.proto == "hls" && !t.snipped {
            note("--- preset \(t.preset) ---")
            let target = StreamPick.requestURL(t, authorization: auth)
            guard let reply = try? await api.get(target) as? [String: Any], let s = reply["url"] as? String, let url = URL(string: s) else { note("no stream address"); continue }
            note("stream host=\(url.host ?? "?") path_ext=\(url.pathExtension)")
            guard let (text, base) = await playlist(url, plain, note) else { continue }
            try? sanitize(text).write(to: dir.appendingPathComponent("playlist_\(t.preset).m3u8"), atomically: true, encoding: .utf8)
            let parsed = parse(text, base: base)
            note("playlist: segments=\(parsed.segments.count) map=\(parsed.map != nil) key=\(text.contains("#EXT-X-KEY")) byterange=\(text.contains("#EXT-X-BYTERANGE")) endlist=\(text.contains("#EXT-X-ENDLIST")) version=\(text.components(separatedBy: "#EXT-X-VERSION:").dropFirst().first?.prefix(2) ?? "-")")
            if let map = parsed.map { await save(map, "init_\(t.preset)", dir, plain, note) }
            for (i, seg) in parsed.segments.prefix(3).enumerated() { await save(seg, "seg\(i)_\(t.preset)", dir, plain, note) }
        }
    }

    /// Reads a media playlist; when the address leads to a master playlist, follows its first variant.
    private static func playlist(_ url: URL, _ session: URLSession, _ note: (String) -> Void) async -> (String, URL)? {
        var current = url
        for _ in 0..<2 {
            guard let (data, resp) = try? await session.data(from: current), let http = resp as? HTTPURLResponse else { note("playlist request failed"); return nil }
            note("playlist GET status=\(http.statusCode) content-type=\(http.value(forHTTPHeaderField: "Content-Type") ?? "-") acao=\(http.value(forHTTPHeaderField: "Access-Control-Allow-Origin") ?? "-") bytes=\(data.count)")
            guard http.statusCode == 200, let text = String(data: data, encoding: .utf8) else { return nil }
            if text.contains("#EXT-X-STREAM-INF") {
                let lines = text.split(separator: "\n").map(String.init)
                if let i = lines.firstIndex(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }), i + 1 < lines.count, let next = URL(string: lines[i + 1], relativeTo: current)?.absoluteURL {
                    note("master playlist: following the first variant"); current = next; continue
                }
                return nil
            }
            return (text, current)
        }
        return nil
    }

    private static func parse(_ text: String, base: URL) -> (map: URL?, segments: [URL]) {
        var map: URL?
        var segs: [URL] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-MAP:"), let r = line.range(of: "URI=\"") {
                let rest = line[r.upperBound...]
                if let end = rest.firstIndex(of: "\"") { map = URL(string: String(rest[..<end]), relativeTo: base)?.absoluteURL }
            } else if !line.hasPrefix("#"), !line.isEmpty, let u = URL(string: line, relativeTo: base)?.absoluteURL { segs.append(u) }
        }
        return (map, segs)
    }

    /// Cuts the query string off every address in a playlist (the signatures are secrets).
    private static func sanitize(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "\\?[^\"\\s,]*") else { return "" }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "?<cut>")
    }

    private static func save(_ url: URL, _ name: String, _ dir: URL, _ session: URLSession, _ note: (String) -> Void) async {
        guard let (data, resp) = try? await session.data(from: url), let http = resp as? HTTPURLResponse else { note("\(name): request failed"); return }
        let head = data.prefix(12).map { String(format: "%02x", $0) }.joined()
        note("\(name): status=\(http.statusCode) content-type=\(http.value(forHTTPHeaderField: "Content-Type") ?? "-") acao=\(http.value(forHTTPHeaderField: "Access-Control-Allow-Origin") ?? "-") bytes=\(data.count) first12=\(head)")
        if http.statusCode == 200 { try? data.write(to: dir.appendingPathComponent(name + ".bin")) }
    }
}
