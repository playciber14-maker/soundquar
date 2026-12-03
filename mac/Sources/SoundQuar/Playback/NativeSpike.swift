import AppKit
import AVFoundation

/// Stage M0 check (`SoundQuar --native-spike <track link>`): can the app get a stream of a public track itself and play it?
/// Reads the track through the logged-in page (like every other page), asks for the stream address, plays 10 seconds
/// with AVPlayer and writes a short report. The report holds only formats and host names: no tokens, no full stream addresses.
@MainActor
enum NativeSpike {
    static var reportURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoundQuar/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("native-spike.txt")
    }

    static func run(link: String, api: SCApi) async {
        var out = ["native-spike \(Date())"]
        func note(_ s: String) { out.append(s); try? out.joined(separator: "\n").write(to: reportURL, atomically: true, encoding: .utf8) }
        defer { note("end"); NSApp.terminate(nil) }

        var link = link
        if let u = URL(string: link), u.host == "on.soundcloud.com" {        // short link: follow the redirect to the real address
            if let (_, r) = try? await URLSession.shared.data(from: u), let final = r.url, final.host?.hasSuffix("soundcloud.com") == true, final.host != "on.soundcloud.com" {
                link = final.absoluteString.components(separatedBy: "?").first ?? final.absoluteString
                note("short link resolved to: \(link)")
            } else { note("short link: could not follow"); return }
        }
        let enc = link.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? link
        guard let track = try? await api.get("/resolve?url=\(enc)") as? [String: Any] else { note("resolve: failed"); return }
        note("track id=\((track["id"] as? NSNumber)?.intValue ?? -1) kind=\(track["kind"] as? String ?? "?") policy=\(track["policy"] as? String ?? "-") streamable=\(track["streamable"] as? Bool ?? false) duration_ms=\((track["duration"] as? NSNumber)?.intValue ?? 0)")
        let hasAuth = !((track["track_authorization"] as? String) ?? "").isEmpty
        note("track_authorization present: \(hasAuth)")
        guard let media = track["media"] as? [String: Any], let list = media["transcodings"] as? [[String: Any]] else { note("no media.transcodings"); return }
        for (i, t) in list.enumerated() {
            let f = t["format"] as? [String: Any]
            note("transcoding[\(i)] preset=\(t["preset"] as? String ?? "?") protocol=\(f?["protocol"] as? String ?? "?") mime=\(f?["mime_type"] as? String ?? "?") snipped=\(t["snipped"] as? Bool ?? false)")
        }

        // M1 + M2 together: the stream address comes from StreamResolver, the sound from NativePlayer.
        guard let id = (track["id"] as? NSNumber)?.intValue else { note("no track id"); return }
        await probeN0(trackId: id, trackStationUrn: track["station_urn"] as? String, api: api, note: note)
        await probeN2(api: api, note: note)
        await probeN4(trackId: id, api: api, note: note)
        // N3 (read only): the like list the heart uses, and whether the spike track is in it
        let likedIds = try? await api.likedTrackIds()
        note("N3 SCApi.likedTrackIds: count=\(likedIds?.count ?? -1) contains_spike_track=\(likedIds?.contains(id) ?? false)")
        if let likes = try? await api.likedTracks(maxItems: 5000) { note("N3 /users/{me}/track_likes: count=\(likes.count) all_in_ids=\(Set(likes.map(\.track.id)).isSubset(of: likedIds ?? []))") }
        let resolver = StreamResolver(api: api)
        let player = NativePlayer()
        var seen: [String] = []
        player.onEvent = { e in
            let name = "\(e.status)"
            if seen.last != name { seen.append(name) }
        }
        player.load { try await resolver.streamURL(trackId: id) }
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if player.position >= 10 { break }
            if case .failed = player.status { break }
        }
        note("NativePlayer: status=\(player.status) position=\(String(format: "%.1f", player.position)) duration=\(String(format: "%.1f", player.duration)) statuses=\(seen.joined(separator: " > "))")
        // pause, jump to 60 s, play 3 s more: seek on a stream
        player.pause()
        let before = player.position
        player.seek(to: 60)
        player.play()
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        note("after seek to 60 s: status=\(player.status) position=\(String(format: "%.1f", player.position)) (was \(String(format: "%.1f", before)))")
        player.stop()
    }

    // MARK: Step N0 probes (reads only: GET through SCApi.get; the report holds key names, counts and error codes, never values)

    /// "key:type" list of one JSON object, sorted; arrays and nested values are shown as a type only.
    private static func shapeOf(_ v: Any?) -> String {
        guard let v else { return "nil" }
        if let d = v as? [String: Any] {
            return "{" + d.keys.sorted().map { k in "\(k):\(typeName(d[k]))" }.joined(separator: ",") + "}"
        }
        if let a = v as? [Any] { return "array(\(a.count))" }
        return typeName(v)
    }
    private static func typeName(_ v: Any?) -> String {
        switch v {
        case nil: return "nil"
        case is NSNull: return "null"
        case let n as NSNumber: return CFGetTypeID(n) == CFBooleanGetTypeID() ? "bool" : "number"
        case is String: return "string"
        case let a as [Any]: return "array(\(a.count))"
        case is [String: Any]: return "object"
        default: return "other"
        }
    }

    /// One GET probe: `ok` plus the parsed JSON, or `err` with the short error text (the `http_NNN` code, no body).
    private static func probe(_ path: String, api: SCApi) async -> (Any?, String) {
        do { return (try await api.get(path), "ok") }
        catch let e as SCApi.ApiError {
            if case .http(let code) = e { return (nil, code) }
            return (nil, "\(e)")
        } catch { return (nil, "error") }
    }

    /// Step N4 (reads only): which "policy" values the related tracks carry, and what the stream resolver does with tracks that are
    /// not plain ALLOW/MONETIZE (Go+ previews, blocked): it should fail at once with a clear error, not hang.
    private static func probeN4(trackId id: Int, api: SCApi, note: (String) -> Void) async {
        note("--- N4 probes (reads only) ---")
        guard let me = try? await api.myUserId(),
              let page = try? await api.get("/tracks/\(id)/related?limit=50&linked_partitioning=1&offset=0&user_id=\(me)") as? [String: Any],
              let col = page["collection"] as? [[String: Any]] else { note("N4: related not readable"); return }
        var counts: [String: Int] = [:]
        for t in col { counts[(t["policy"] as? String) ?? "-", default: 0] += 1 }
        note("N4 policies among \(col.count) related tracks: \(counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
        let resolver = StreamResolver(api: api)
        var tried = 0
        for t in col where tried < 4 {
            let pol = (t["policy"] as? String) ?? "-"
            guard pol != "ALLOW" && pol != "MONETIZE", let tid = (t["id"] as? NSNumber)?.intValue else { continue }
            tried += 1
            let t0 = Date()
            do {
                _ = try await resolver.streamURL(trackId: tid)
                note("N4 policy=\(pol): a stream address WAS returned (\(String(format: "%.2f", Date().timeIntervalSince(t0))) s)")
            } catch {
                let permanent = (error as? PermanentFailing)?.isPermanent == true
                note("N4 policy=\(pol): resolver error=\(error) permanent=\(permanent) in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
            }
        }
        if tried == 0 { note("N4: no non-ALLOW/MONETIZE track among the related ones, nothing to try") }
        // a track id that does not exist (deleted): must also fail at once
        let t0 = Date()
        do { _ = try await resolver.streamURL(trackId: 1); note("N4 id 1: address returned") }
        catch { note("N4 missing track: error=\(error) permanent=\((error as? PermanentFailing)?.isPermanent == true) in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s") }
        note("--- N4 probes end ---")
    }

    /// Step N2: reads whole playlists through SCApi.playlistTracks (an own playlist, an album, a mix, a chart) and reports only counts.
    private static func probeN2(api: SCApi, note: (String) -> Void) async {
        note("--- N2 probes (reads only) ---")
        var refs: [(String, PlaylistRef)] = []
        if let lib = try? await api.libraryPlaylists(maxItems: 300) {
            if let p = lib.first(where: { !$0.isAlbum && $0.trackCount > 55 }) { refs.append(("own playlist >55 tracks", PlaylistRef(p))) }
            if let p = lib.first(where: { !$0.isAlbum && $0.trackCount > 0 && $0.trackCount <= 55 }) { refs.append(("own playlist", PlaylistRef(p))) }
            if let p = lib.first(where: { $0.isAlbum && $0.trackCount > 0 }) { refs.append(("album", PlaylistRef(p))) }
        }
        if let sel = try? await api.mixedSelections() {
            if let m = sel.sections.flatMap(\.items).first(where: { $0.isSystem && !$0.isGenreChart }) { refs.append(("mix", PlaylistRef(m))) }
            if let c = sel.charts.first { refs.append(("chart", PlaylistRef(c))) }
        }
        note("N2 refs found: \(refs.map(\.0).joined(separator: ", "))")
        for (label, ref) in refs {
            let t0 = Date()
            var sizes: [Int] = [], firstAt: Double?, ids: [Int] = []
            do {
                try await api.playlistTracks(ref) { batch in
                    if firstAt == nil { firstAt = Date().timeIntervalSince(t0) }
                    sizes.append(batch.count); ids += batch.map(\.id); return true
                }
                note("N2 \(label): listed=\(ref.trackCount) loaded=\(ids.count) unique=\(Set(ids).count) batches=\(sizes) first_batch_after=\(String(format: "%.2f", firstAt ?? -1)) s total=\(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
            } catch { note("N2 \(label): error after \(ids.count) tracks: \(error)") }
        }
        note("--- N2 probes end ---")
    }

    private static func probeN0(trackId id: Int, trackStationUrn: String?, api: SCApi, note: (String) -> Void) async {
        note("--- N0 probes (reads only) ---")
        guard let meId = try? await api.myUserId() else { note("N0: /me failed, probes stopped"); return }
        note("N0: /me id obtained")

        // 1. Which tracks are liked.
        let (idsJSON, idsStatus) = await probe("/me/track_likes/ids?limit=5000&linked_partitioning=1", api: api)
        var knownLiked: Int?
        if let d = idsJSON as? [String: Any] {
            let col = d["collection"] as? [Any] ?? []
            let nums = col.compactMap { ($0 as? NSNumber)?.intValue }
            knownLiked = nums.first
            note("N0 /me/track_likes/ids: status=\(idsStatus) shape=\(shapeOf(d)) collection=\(col.count) numbers=\(nums.count) next_href=\(d["next_href"] is String ? "string" : "none") contains_spike_track=\(nums.contains(id))")
        } else { note("N0 /me/track_likes/ids: status=\(idsStatus) shape=\(shapeOf(idsJSON))") }

        // 1b. Follow next_href: how many pages and ids in total (is one page enough to answer "is it liked").
        if var next = (idsJSON as? [String: Any])?["next_href"] as? String {
            var pages = [(idsJSON as? [String: Any])?["collection"].flatMap { ($0 as? [Any])?.count } ?? 0]
            var allIds = Set(((idsJSON as? [String: Any])?["collection"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue })
            for _ in 0..<30 {
                let (pj, ps) = await probe(next, api: api)
                guard let pd = pj as? [String: Any] else { note("N0 ids next page: status=\(ps)"); break }
                let col = pd["collection"] as? [Any] ?? []
                pages.append(col.count)
                allIds.formUnion(col.compactMap { ($0 as? NSNumber)?.intValue })
                guard let n = pd["next_href"] as? String, !col.isEmpty else { break }
                next = n
            }
            note("N0 ids paging: pages=\(pages.count) sizes=\(pages) unique_total=\(allIds.count) contains_spike_track=\(allIds.contains(id))")
        }

        // 2. Single-track like check: one id the account likes (taken from the list) and the spike track.
        if let liked = knownLiked {
            let (j, s) = await probe("/users/\(meId)/track_likes/\(liked)", api: api)
            note("N0 /users/{me}/track_likes/{liked id}: status=\(s) shape=\(shapeOf(j))")
        }
        let (j2, s2) = await probe("/users/\(meId)/track_likes/\(id)", api: api)
        note("N0 /users/{me}/track_likes/{spike track}: status=\(s2) shape=\(shapeOf(j2))")

        // 3. What to play next: related tracks, the way the site asks (limit, linked_partitioning, offset, user_id).
        for limit in [10, 50] {
            let (j, s) = await probe("/tracks/\(id)/related?limit=\(limit)&linked_partitioning=1&offset=0&user_id=\(meId)", api: api)
            if let d = j as? [String: Any] {
                let col = d["collection"] as? [[String: Any]] ?? []
                let full = col.filter { ($0["title"] as? String) != nil && (($0["media"] as? [String: Any])?["transcodings"] as? [Any])?.isEmpty == false }.count
                let ids = col.compactMap { ($0["id"] as? NSNumber)?.intValue }
                let kinds = Set(col.compactMap { $0["kind"] as? String }).sorted().joined(separator: "|")
                note("N0 /tracks/{id}/related limit=\(limit): status=\(s) top=\(shapeOf(d)) items=\(col.count) full_with_transcodings=\(full) kinds=\(kinds) unique_ids=\(Set(ids).count) contains_spike_track=\(ids.contains(id)) next_href=\(d["next_href"] is String ? "string" : "none")")
                if limit == 10, let first = col.first { note("N0 related item[0] keys=\(shapeOf(first))") }
            } else { note("N0 /tracks/{id}/related limit=\(limit): status=\(s) shape=\(shapeOf(j))") }
        }
        // the same without user_id (does the site need it?)
        let (j3, s3) = await probe("/tracks/\(id)/related?limit=10&linked_partitioning=1&offset=0", api: api)
        note("N0 related without user_id: status=\(s3) items=\(((j3 as? [String: Any])?["collection"] as? [Any])?.count ?? -1)")

        // 4. Station candidate (the track carries a station_urn field).
        note("N0 track station_urn present: \(trackStationUrn != nil)")
        let stationUrn = trackStationUrn ?? "soundcloud:track-stations:\(id)"
        let (j4, s4) = await probe("/stations/\(stationUrn)/tracks?limit=10&linked_partitioning=1", api: api)
        if let d = j4 as? [String: Any] {
            let col = d["collection"] as? [[String: Any]] ?? []
            let full = col.filter { ($0["title"] as? String) != nil }.count
            note("N0 /stations/{urn}/tracks: status=\(s4) top=\(shapeOf(d)) items=\(col.count) with_title=\(full) next_href=\(d["next_href"] is String ? "string" : "none")")
            if let first = col.first { note("N0 station item[0] keys=\(shapeOf(first))") }
        } else { note("N0 /stations/{urn}/tracks: status=\(s4) shape=\(shapeOf(j4))") }
        let (j5, s5) = await probe("/stations/\(stationUrn)/tracks", api: api)
        note("N0 /stations/{urn}/tracks without query: status=\(s5) shape=\(shapeOf(j5))")
        let (j6, s6) = await probe("/stations/\(stationUrn)", api: api)
        note("N0 /stations/{urn}: status=\(s6) shape=\(shapeOf(j6))")
        note("--- N0 probes end ---")
    }
}
