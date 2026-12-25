import AppKit
import Combine
import WebKit

/// Checks of the user's own playlists (0.14.0) on a pretend SoundCloud: whatever goes wrong, no track of a playlist is lost.
extension SelfTest {
    /// A SoundCloud of a few playlists that can fail in every way the real one could.
    @MainActor private final class PretendSite {
        struct Down: LocalizedError { var errorDescription: String? { "нет связи" } }
        var lists: [Int: [Int]] = [:]
        var owner: [Int: Int] = [:]
        var writes: [[Int]] = []
        var reads = 0
        var spoil: (([String: Any]) -> [String: Any])?         // what a read answers instead
        var refuse: Error?                                      // a write is refused, nothing changes
        var breakAfter = false                                  // a write is made, but its answer is lost
        var drop = 0                                            // a write silently loses that many old tracks
        var lag = 0                                             // so many reads after a write still show the old list
        var slow = false
        private var old: [Int: [Int]] = [:]
        private var stale = 0

        var site: PlaylistWriter.Site {
            .init(me: { 7 },
                  read: { [self] id in
                      reads += 1
                      if slow { try await Task.sleep(nanoseconds: 30_000_000) }
                      guard var ids = lists[id] else { throw SCApi.ApiError.http("http_404") }
                      if stale > 0, let o = old[id] { stale -= 1; ids = o }
                      let json: [String: Any] = ["id": id, "user_id": owner[id] ?? 7, "track_count": ids.count,
                                                 "tracks": ids.enumerated().map { $0 < 5 ? ["id": $1, "title": "t\($1)"] : ["id": $1] as [String: Any] }]
                      return spoil?(json) ?? json
                  },
                  create: { [self] title, isPrivate, tracks in
                      if let refuse { throw refuse }
                      let id = 900 + lists.count
                      lists[id] = tracks
                      return ["id": id, "title": title, "public": !isPrivate, "track_count": tracks.count, "user_id": 7]
                  },
                  write: { [self] id, tracks in
                      if slow { try await Task.sleep(nanoseconds: 30_000_000) }
                      if let refuse { throw refuse }
                      writes.append(tracks)
                      old[id] = lists[id]; stale = lag
                      lists[id] = Array(tracks.dropFirst(drop))
                      if breakAfter { throw Down() }
                  })
        }
    }

    @MainActor private static func result<T>(_ work: @escaping @MainActor () async throws -> T) -> Result<T, Error> {
        var out: Result<T, Error>?
        Task { @MainActor in do { out = .success(try await work()) } catch { out = .failure(error) } }
        pump(6) { out != nil }
        return out ?? .failure(SCApi.ApiError.timedOut)
    }

    @MainActor static func playlistWriteCheck() {
        func made(_ list: [Int], _ set: (PretendSite) -> Void = { _ in }) -> (PretendSite, PlaylistWriter) {
            let s = PretendSite(); s.lists[1] = list; set(s)
            return (s, PlaylistWriter(site: s.site, pause: 5_000_000))
        }
        func add(_ track: Int, _ w: PlaylistWriter, to id: Int = 1) -> Result<PlaylistWriter.Added, Error> { result { try await w.add(track: track, to: id) } }
        func failed(_ r: Result<PlaylistWriter.Added, Error>, _ e: PlaylistError) -> Bool {
            if case .failure(let x) = r { return (x as? PlaylistError) == e }; return false
        }
        func ok(_ r: Result<PlaylistWriter.Added, Error>, _ a: PlaylistWriter.Added) -> Bool { (try? r.get()) == a }
        let seventeen = Array(101...117)

        do {
            let (s, w) = made(seventeen), r = add(5, w)
            check(ok(r, .added(count: 18)) && s.lists[1] == seventeen + [5], "playlist: the track goes to the end, the rest stays in order (\(r))")
            check(s.writes.count == 1 && s.reads == 2, "playlist: read, written once, read again (\(s.reads), \(s.writes.count))")
        }
        do {
            let (s, w) = made(seventeen), r = add(110, w)
            check(ok(r, .already) && s.writes.isEmpty, "playlist: a track that is there is not written again (\(r))")
        }
        do {
            let (s, w) = made([]), r = add(5, w)
            check(ok(r, .added(count: 1)) && s.lists[1] == [5], "playlist: a track into an empty one (\(r))")
        }
        do {
            let (s, w) = made(Array(1...500)), r = add(9999, w)
            check(failed(r, .full) && s.writes.isEmpty, "playlist: 500 tracks, nothing is written (\(r))")
            let (s2, w2) = made(Array(1...499)), r2 = add(9999, w2)
            check(ok(r2, .added(count: 500)) && s2.lists[1]?.count == 500, "playlist: the 500th track still fits (\(r2))")
        }
        // a list that did not come whole is never written back
        let bad: [(String, ([String: Any]) -> [String: Any])] = [
            ("fewer tracks than its number says", { var j = $0; j["tracks"] = Array((j["tracks"] as! [[String: Any]]).prefix(12)); return j }),
            ("one entry without a number", { var j = $0; var t = j["tracks"] as! [[String: Any]]; t[6] = ["title": "deleted"]; j["tracks"] = t; return j }),
            // the rest agrees with its number of tracks, so only the entry itself gives it away
            ("one entry without a number, not counted", { var j = $0; var t = j["tracks"] as! [[String: Any]]; t[6] = ["title": "deleted"]; j["tracks"] = t; j["track_count"] = 16; return j }),
            ("one entry with number 0", { var j = $0; var t = j["tracks"] as! [[String: Any]]; t[6] = ["id": 0]; j["tracks"] = t; return j }),
            ("no list at all", { var j = $0; j["tracks"] = nil; return j }),
            ("no number of tracks", { var j = $0; j["track_count"] = nil; return j }),
            ("no owner", { var j = $0; j["user_id"] = nil; return j }),
            ("a track twice", { var j = $0; var t = j["tracks"] as! [[String: Any]]; t[6] = t[5]; j["tracks"] = t; return j }),
        ]
        for (name, spoil) in bad {
            let (s, w) = made(seventeen) { $0.spoil = spoil }, r = add(5, w)
            check(failed(r, .incomplete) && s.writes.isEmpty && s.lists[1] == seventeen, "playlist: \(name): nothing is written (\(r))")
        }
        do {
            let (s, w) = made(seventeen) { $0.owner[1] = 8 }, r = add(5, w)
            check(failed(r, .notYours) && s.writes.isEmpty, "playlist: another person's is not touched (\(r))")
            let r2 = add(5, w, to: 77)
            check({ if case .failure = r2 { return true }; return false }() && s.writes.isEmpty, "playlist: a missing one is an error (\(r2))")
        }
        do {
            let (s, w) = made(seventeen) { $0.refuse = SCApi.ApiError.http("http_403") }, r = add(5, w)
            var code = ""
            if case .failure(let e) = r { code = e.localizedDescription }
            check(code.contains("http_403") && s.lists[1] == seventeen, "playlist: a refusal is told, nothing changed (\(code))")
        }
        do {
            let (s, w) = made(seventeen) { $0.breakAfter = true }, r = add(5, w)
            check(ok(r, .added(count: 18)) && s.lists[1] == seventeen + [5] && s.writes.count == 1, "playlist: the answer was lost, the change was not: seen and not repeated (\(r))")
        }
        do {
            let (s, w) = made(seventeen) { $0.lag = 2 }, r = add(5, w)
            check(ok(r, .added(count: 18)) && s.writes.count == 1, "playlist: a site that shows the change late is waited for (\(r), \(s.reads) reads)")
        }
        do {
            let (_, w) = made(seventeen) { $0.drop = 3 }, r = add(5, w)
            check(failed(r, .lost(3)), "playlist: a loss on the site's side is told (\(r))")
            // the first look still shows the old list, which has every track: not to be taken for a good end
            let (_, w2) = made(seventeen) { $0.lag = 1; $0.drop = 3 }, r2 = add(5, w2)
            check(failed(r2, .lost(3)), "playlist: a loss that shows only later is told too (\(r2))")
        }
        // several at once: one after another, none overwrites another
        do {
            let (s, w) = made(seventeen) { $0.slow = true }
            var done = 0
            for t in 1...6 { Task { @MainActor in _ = try? await w.add(track: t, to: 1); done += 1 } }
            pump(6) { done == 6 }
            check(s.lists[1] == seventeen + Array(1...6), "playlist: six adds at once, all six are in, in order (\(s.lists[1]?.suffix(7) ?? []))")
            s.refuse = PretendSite.Down()
            _ = add(50, w)
            s.refuse = nil
            check(ok(add(51, w), .added(count: 24)), "playlist: after a failed add the next one works")
        }
        // names
        func title(_ t: String) -> String { do { return try PlaylistRules.title(t) } catch { return "! \(error)" } }
        check(title("  Ночь \n") == "Ночь" && title(" \n ") == "! noTitle" && title(String(repeating: "я", count: 256)) == "! longTitle"
              && title(String(repeating: "я", count: 255)).count == 255, "playlist: the name is trimmed, not empty, at most 255 signs")
        do {
            let (s, w) = made([]), r = result { try await w.create(title: " Дорога ", isPrivate: true, tracks: [5]) }
            let p = try? r.get()
            check(p?.title == "Дорога" && p?.isPublic == false && p?.trackCount == 1 && p?.ownerId == 7 && p?.isAlbum == false && s.lists[p?.id ?? 0] == [5],
                  "playlist: a new one is closed, own, with its first track (\(r))")
            let open = result { try await w.create(title: "Всем", isPrivate: false, tracks: []) }
            check((try? open.get())?.isPublic == true, "playlist: a new open one")
        }
        playlistBookCheck()
        playlistFollowCheck()
        playlistBridgeCheck()
        playlistEscapeCheck()
    }

    /// What the user sees: messages, the card, the library.
    @MainActor private static func playlistBookCheck() {
        let s = PretendSite(); s.lists[1] = [101, 102]; s.lists[2] = Array(1001...1500)
        func item(_ id: Int, _ title: String) -> PlaylistItem {
            PlaylistItem(libraryItem: ["playlist": ["id": id, "title": title, "track_count": s.lists[id]?.count ?? 0, "user_id": 7]])!
        }
        let own = CurrentValueSubject<[PlaylistItem], Never>([item(1, "Ночь"), item(2, "Всё подряд")])
        let book = PlaylistBook(writer: PlaylistWriter(site: s.site, pause: 5_000_000), own: own.eraseToAnyPublisher())
        var said: [String] = [], added: [[Int]] = [], created: [(PlaylistItem, Int?)] = [], unsure = 0
        book.say = { t, _ in said.append(t) }
        book.onAdded = { t, id, n in added.append([t.id, id, n]) }
        book.onCreated = { p, t in created.append((p, t?.id)) }
        book.onUnsure = { unsure += 1 }
        func run(_ t: Task<Void, Never>?) { var done = false; Task { await t?.value; done = true }; pump(6) { done } }

        check(book.playlists.map(\.title) == ["Ночь", "Всё подряд"], "playlist menu: the library's own ones")
        run(book.add(track(nil, id: 5), to: book.playlists[0]))
        run(book.add(track(nil, id: 5), to: book.playlists[0]))
        run(book.add(track(nil, id: 5), to: book.playlists[1]))
        s.lists[2] = [1]; s.lists[1] = nil
        run(book.add(track(nil, id: 6), to: book.playlists[0]))
        check(Array(said.prefix(3)) == ["Добавлено в «Ночь»", "Уже есть в «Ночь»", "В «Всё подряд» уже 500 треков, больше SoundCloud не разрешает"],
              "playlist messages: added, already there, full (\(said))")
        check(said.last?.hasPrefix("Не добавлено в «Ночь»") == true, "playlist messages: a failure says so (\(said.last ?? ""))")
        check(added == [[5, 1, 3]], "playlist: only a real add is passed on (\(added))")

        // the card
        book.openDraft(track: track(nil, id: 8))
        check(book.draft?.isPrivate == true && book.draft?.title == "", "new playlist card: closed at first")
        run(book.create())
        check(book.draft?.error == PlaylistError.noTitle.errorDescription && created.isEmpty, "new playlist card: no name, nothing is sent")
        book.draft?.title = "Дорога"
        s.refuse = SCApi.ApiError.http("http_500")
        run(book.create())
        check(book.draft?.title == "Дорога" && book.draft?.saving == false && book.draft?.error?.contains("http_500") == true && unsure == 0,
              "new playlist card: a refusal keeps what was typed (\(book.draft?.error ?? ""))")
        s.refuse = SCApi.ApiError.timedOut
        run(book.create())
        check(unsure == 1 && book.draft?.error?.contains("мог появиться") == true, "new playlist card: no answer: look before trying again")
        s.refuse = nil
        run(book.create())
        check(book.draft == nil && created.count == 1 && created.first?.1 == 8 && s.lists[created.first?.0.id ?? 0] == [8], "new playlist card: made with the track, closed")
        check(said.last == "Плейлист «Дорога» создан, трек уже в нём", "new playlist card: says so (\(said.last ?? ""))")
        book.openDraft(); book.draft?.title = "Пусто"
        let first = book.create(), second = book.create()
        book.closeDraft()
        check(second == nil && book.draft != nil, "new playlist card: a second click does nothing, it stays open while saving")
        run(first)
        check(created.count == 2 && created.last?.1 == nil && said.last == "Плейлист «Пусто» создан", "new playlist card: an empty one, once (\(created.count))")
    }

    /// The library shelf and the playlist page follow at once, and a load that began earlier does not undo it.
    @MainActor private static func playlistFollowCheck() {
        func item(_ id: Int, _ n: Int, art: String? = nil) -> PlaylistItem {
            var j: [String: Any] = ["id": id, "title": "p\(id)", "track_count": n, "user_id": 7]
            if let art { j["artwork_url"] = art }
            return PlaylistItem(libraryItem: ["playlist": j])!
        }
        let cover = Track(json: ["id": 5, "title": "t5", "artwork_url": "https://x/5.jpg", "duration": 60_000])!
        let snap = LibraryModel.Snapshot(profile: UserProfile(id: 7, username: "u", avatarURL: nil), fingerprint: nil, recent: [], liked: [], likedPool: [],
                                         month: LibraryModel.MonthStats(), ownPlaylists: [item(1, 2, art: "https://x/1.jpg")], likedPlaylists: [], likedAlbums: [],
                                         artists: [], fresh: [], likedCount: 0, historyCount: 0)
        let lib = LibraryModel(api: SCApi()); lib.showPreview(snap)
        lib.noteCreated(item(2, 1), first: cover)
        lib.noteAdded(cover, to: 1, count: 3)
        lib.noteAdded(cover, to: 99, count: 3)
        check(lib.ownPlaylists.map(\.id) == [2, 1] && lib.ownPlaylists.map(\.trackCount) == [1, 3], "library: a new playlist is first, the count follows (\(lib.ownPlaylists.map(\.trackCount)))")
        check(lib.ownPlaylists.map { $0.artworkURL?.lastPathComponent } == ["5.jpg", "1.jpg"], "library: a new playlist gets its first track's cover, others keep theirs")
        check(LibraryModel.merge([item(1, 2)], [item(1, 3), item(2, 1)]).map(\.trackCount) == [1, 3]
              && LibraryModel.merge([item(1, 9)], [item(1, 3)]).map(\.trackCount) == [9], "library: a load that began earlier keeps what was changed since")

        let page = PlaylistModel(api: SCApi())
        page.remember("1", ids: [101, 102], tracks: [track(nil, id: 101), track(nil, id: 102)])
        page.open(PlaylistRef(item(1, 2)))
        page.noteAdded(cover, to: 1)
        page.noteAdded(cover, to: 1)
        check(page.tracks.map(\.id) == [101, 102, 5] && page.totalCount == 3, "playlist page: the new track is at the end, once (\(page.tracks.map(\.id)))")
        page.noteAdded(track(nil, id: 6), to: 44)
        check(page.tracks.count == 3, "playlist page: another playlist's track does not show here")
    }

    /// The page's side: exactly the two requests of the site's own window, and nothing for anything else.
    @MainActor private static func playlistBridgeCheck() {
        guard let bridgeJS = AppResources.string("api-bridge.js") else { check(false, "playlist bridge: api-bridge.js missing"); return }
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        wv.loadHTMLString("<html><body></body></html>", baseURL: URL(string: "https://soundcloud.com/"))
        pump(5) { !wv.isLoading }
        func js(_ code: String, _ args: [String: Any] = [:]) -> Any? {
            var out: Any?, done = false
            wv.callAsyncJavaScript(code, arguments: args, in: nil, in: .page) { r in if case .success(let v) = r { out = v }; done = true }
            pump(4) { done }
            return out
        }
        _ = js("window.__calls = []; window.fetch = function (u, i) { window.__calls.push([String(u).split('?')[0], (i && i.method) || 'GET', (i && i.body) || '']); return Promise.resolve({ ok: window.__ok !== false, status: 403, text: function () { return Promise.resolve('{\"id\":5}'); } }); };")
        _ = js(bridgeJS)
        _ = js("await window.fetch('https://api-v2.soundcloud.com/me?client_id=abc', { headers: { Authorization: 'OAuth x' } }); window.__calls = [];")
        func calls() -> [[String]] { (js("var c = window.__calls; window.__calls = []; return c;") as? [[String]]) ?? [] }
        func body(_ s: String) -> NSDictionary? { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? NSDictionary }

        let made = js("return await window.__sqNewPlaylist(t, true, [3, 1]);", ["t": " Ночь \"1\" "]) as? String, c1 = calls()
        check(made == "{\"id\":5}" && c1.count == 1 && c1[0][0] == "https://api-v2.soundcloud.com/playlists" && c1[0][1] == "POST"
              && body(c1[0][2]) == ["playlist": ["title": "Ночь \"1\"", "sharing": "private", "tracks": [3, 1]]] as NSDictionary, "playlist bridge: a new closed one (\(c1))")
        _ = js("return await window.__sqNewPlaylist('a', false, []);")
        check(body(calls().first?[2] ?? "") == ["playlist": ["title": "a", "sharing": "public", "tracks": [Int]()]] as NSDictionary, "playlist bridge: a new open one")
        _ = js("return await window.__sqNewPlaylist('a', 'false', []);")
        check(((body(calls().first?[2] ?? "")?["playlist"] as? NSDictionary)?["sharing"] as? String) == "private", "playlist bridge: open only when plainly asked for")
        _ = js("return await window.__sqSetPlaylistTracks(44, [3, 1, 2]);")
        let c2 = calls()
        check(c2.count == 1 && c2[0][0] == "https://api-v2.soundcloud.com/playlists/44" && c2[0][1] == "PUT"
              && body(c2[0][2]) == ["playlist": ["tracks": [3, 1, 2]]] as NSDictionary, "playlist bridge: the whole list of one (\(c2))")

        let refused = ["__sqSetPlaylistTracks('44/../../me', [1])", "__sqSetPlaylistTracks(0, [1])", "__sqSetPlaylistTracks(44, [])", "__sqSetPlaylistTracks(44, null)",
                       "__sqSetPlaylistTracks(44, [1, 'x'])", "__sqSetPlaylistTracks(44, [1, 1])", "__sqSetPlaylistTracks(44, [1.5])",
                       "__sqSetPlaylistTracks(44, Array.from({ length: 501 }, function (_, i) { return i + 1; }))",
                       "__sqNewPlaylist('  ', true, [])", "__sqNewPlaylist('a'.repeat(256), true, [])", "__sqNewPlaylist('a', true, 'x')"]
            .map { js("return await window.\($0);") as? String ?? "nil" }
        check(refused.allSatisfy { $0.contains("bad_") } && calls().isEmpty, "playlist bridge: anything else is refused without a request (\(refused))")
        _ = js("window.__ok = false;")
        check((js("return await window.__sqSetPlaylistTracks(44, [1]);") as? String ?? "").contains("http_403"), "playlist bridge: a refusal comes back as an error")
        check(js("return Object.keys(window).filter(function (k) { return /^__sq.*(elete|emove)/.test(k); }).length;") as? Int == 0 && !bridgeJS.contains("/playlists/' + Number(id)"),
              "playlist bridge: no way to delete a playlist")
    }

    /// Esc with the queue screen and the card open closes the card only, then the queue.
    @MainActor private static func playlistEscapeCheck() {
        let was = AppMode.preview, preset = SQDesign.preset
        AppMode.preview = true
        defer { AppMode.preview = was; SQDesign.preset = preset }
        for look in [DesignPreset.classic, .ribs] {
            PreviewRenderer.theme.preset = look
            let (window, host, player, _) = PreviewRenderer.makeWindow(page: .home, size: NSSize(width: 1200, height: 800), queueOpen: true, draftOpen: true)
            defer { window.orderOut(nil); window.close() }
            pump(1.2) { false }
            let book = player.trackActions.playlists
            func esc() {
                let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                         characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
                // through the app's event queue, as a real key; what is left of it goes to the window as a key equivalent (this
                // window is never the key one, so AppKit would not hand it over by itself)
                NSApp.postEvent(e, atStart: true)
                if book?.draft != nil {
                    if let got = NSApp.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(0.5), inMode: .default, dequeue: true) { NSApp.sendEvent(got) }
                } else {
                    _ = NSApp.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(0.1), inMode: .default, dequeue: true)
                    _ = host.performKeyEquivalent(with: e)
                }
                pump(0.4) { false }
            }
            check(book?.draft != nil && player.presence.queueOpen, "Esc (\(look)): both are open")
            esc()
            check(book?.draft == nil && player.presence.queueOpen, "Esc (\(look)): the card closes, the queue stays (card \(book?.draft != nil), queue \(player.presence.queueOpen))")
            esc()
            check(!player.presence.queueOpen, "Esc (\(look)): then the queue")
        }
    }
}
