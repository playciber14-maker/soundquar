#if PLAYLIST_CHECK
import AppKit
import WebKit

/// Only in a check build (-DPLAYLIST_CHECK), never in the app: tries the playlist commands on the real account, with no window.
///   --playlist-check read    reads the own playlists and says whether their lists come whole (counts only)
///   --playlist-check write   makes one closed playlist «SoundQuar проверка», adds two tracks, reads it, deletes it
/// The sign-in is taken from the app's own store into this process's memory; nothing is written back to the disk.
@MainActor
enum PlaylistCheck {
    static let title = "SoundQuar проверка"
    private static var bad = 0
    private static func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + what); if !ok { bad += 1 } }

    static func run(_ part: String) -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        AppMode.preview = true
        NSApplication.shared.setActivationPolicy(.prohibited)
        var over = false
        Task { @MainActor in await work(part); over = true }
        while !over { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
        print(bad == 0 ? "PLAYLIST \(part) OK" : "PLAYLIST \(part): \(bad) FAILED")
        return bad == 0 ? 0 : 1
    }

    private static func work(_ part: String) async {
        let config = WebViewFactory.makeConfiguration()
        let memory = WKWebsiteDataStore.nonPersistent()
        var copied = 0
        let opener = WKWebView(frame: .zero, configuration: config)          // an empty page wakes the store up
        opener.loadHTMLString("", baseURL: nil)
        for _ in 0..<20 where copied == 0 {
            for c in await config.websiteDataStore.httpCookieStore.allCookies() where c.domain.hasSuffix("soundcloud.com") {
                await memory.httpCookieStore.setCookie(c); copied += 1
            }
            if copied == 0 { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        print("     sign-in entries read: \(copied)")
        config.websiteDataStore = memory
        guard var source = AppResources.string("api-bridge.js") else { check(false, "bridge"); return }
        // the delete command exists only here, and only for the playlist this check has made
        source = source.replacingOccurrences(of: "  // Only booleans, never the values themselves.", with: """
          window.__sqCheckDelete = async function (id) {
            var res = await originalFetch.call(window, 'https://' + API_HOST + '/playlists/' + Number(id), { method: 'DELETE', headers: auth.headers, credentials: 'include' });
            return JSON.stringify({ status: res.status });
          };
        """)
        config.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: config)
        let api = SCApi()
        api.attach(to: web)
        web.load(URLRequest(url: WebViewFactory.homeURL))
        let me: Int
        do { me = try await api.myUserId() } catch { check(false, "signed in: \(error) (cookies: \(copied))"); return }
        check(true, "signed in, no window, sign-in only in memory")
        let site = api.playlistSite()

        if part == "read" {
            let own = ((try? await api.libraryPlaylists()) ?? []).filter { !$0.isAlbum && $0.ownerId == me }
            check(true, "own playlists: \(own.count)")
            let all = (try? await api.libraryPlaylists()) ?? []
            check(!all.contains { $0.title == title }, "no «\(title)» left; in the library: \(all.count)")
            for p in own.prefix(12) {
                do {
                    let j = try await site.read(p.id)
                    let raw = (j["tracks"] as? [[String: Any]]) ?? [], full = raw.filter { $0["title"] is String }.count
                    let whole = (try? PlaylistRules.wholeList(j, me: me))?.count
                    check(whole != nil, "list \(raw.count), track_count \((j["track_count"] as? NSNumber)?.intValue ?? -1), in full \(full), public \(j["public"] as? Bool ?? true), whole: \(whole.map(String.init) ?? "no")")
                } catch { check(false, "read: \(error)") }
            }
            return
        }

        // two public tracks of other people, from the user's own likes list (read only)
        let likes = ((try? await api.likedTracks(maxItems: 20)) ?? []).map(\.track.id)
        guard likes.count >= 3 else { check(false, "three tracks to try with"); return }
        let before = Set(((try? await api.libraryPlaylists()) ?? []).map(\.id))
        let writer = PlaylistWriter(site: site)
        var made: PlaylistItem?
        do {
            let t0 = Date()
            let p = try await writer.create(title: title, isPrivate: true, tracks: [likes[0]])
            made = p
            check(!before.contains(p.id), "made a new playlist in \(ms(t0)) ms")
            check(p.title == title && !p.isPublic && p.ownerId == me && !p.isAlbum, "title, closed, own: public=\(p.isPublic) album=\(p.isAlbum) own=\(p.ownerId == me) count=\(p.trackCount)")
        } catch { check(false, "create: \(error)") }
        guard let p = made else { return }
        for (i, t) in [likes[1], likes[2]].enumerated() {
            let t0 = Date()
            do { let r = try await writer.add(track: t, to: p.id); check(r == .added(count: i + 2), "added track \(i + 2): \(r) in \(ms(t0)) ms") }
            catch { check(false, "add: \(error)") }
        }
        do { check(try await writer.add(track: likes[1], to: p.id) == .already, "the same track again: already there") } catch { check(false, "again: \(error)") }
        if let j = try? await site.read(p.id) {
            check((try? PlaylistRules.wholeList(j, me: me)) == Array(likes.prefix(3)), "the list on the site: three tracks in order")
            check((j["title"] as? String) == title, "title kept after the changes")
            check((j["sharing"] as? String) == "private", "still closed: \(j["sharing"] as? String ?? "?")")
        }
        let seen = ((try? await api.libraryPlaylists()) ?? []).contains { $0.id == p.id }
        print("     in the library list at once: \(seen)")

        // an empty one: does the site take it?
        var empty: PlaylistItem?
        do { empty = try await writer.create(title: title, isPrivate: true, tracks: []); print("     an empty playlist: taken, count \(empty?.trackCount ?? -1)") }
        catch { print("     an empty playlist: refused, \(error)") }
        if let e = empty {
            do { let r = try await writer.add(track: likes[0], to: e.id); check(r == .added(count: 1), "a track into the empty one: \(r)") } catch { check(false, "into the empty one: \(error)") }
        }

        // delete only what was made here: a new number, this title, closed, at most three tracks
        for id in [p.id, empty?.id].compactMap({ $0 }) {
            guard !before.contains(id), let j = try? await site.read(id), (j["title"] as? String) == title, (j["sharing"] as? String) == "private",
                  ((j["tracks"] as? [Any])?.count ?? 99) <= 3 else { check(false, "playlist \(id) does not look like the one made here: NOT deleted"); continue }
            let r = try? await api.call("__sqCheckDelete(id)", ["id": id]) as? [String: Any]
            check(((r?["status"] as? NSNumber)?.intValue ?? 0) / 100 == 2, "deleted: \(r?["status"] ?? "no answer")")
        }
        let t1 = Date()
        var after = Set<Int>()
        for _ in 0..<15 {                                                     // the library list follows a deletion a little later
            after = Set(((try? await api.libraryPlaylists()) ?? []).map(\.id))
            if after == before { break }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        check(after == before, "the library is as it was (\(before.count) playlists), after \(ms(t1)) ms; extra \(after.subtracting(before).count), missing \(before.subtracting(after).count)")
    }

    private static func ms(_ t: Date) -> Int { Int(Date().timeIntervalSince(t) * 1000) }
}
#endif
