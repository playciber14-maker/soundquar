import CryptoKit
import Foundation

/// Updates (0.9.0): versions, the manifest, the signature, the decision to show the button, the setting, the place
/// check, unpacking and swapping a made-up .app in a temporary folder. No network, the Mac's settings are not touched
/// (the controller gets its own setting), and nothing outside a temporary folder is changed.
extension SelfTest {
    @MainActor static func updateCheck() {
        let fm = FileManager.default
        let v = { (s: String) in AppVersion(s)! }

        // --- versions: numbers, not text
        for s in ["0.9.0", "v0.9.0", " 1.2.3 ", "10.20.30", "0.0.0"] { check(AppVersion(s) != nil, "update version parses \(s)") }
        for s in ["", "0.9", "0.9.0.1", "0.9.1-beta", "0.9.1+5", "a.b.c", "0..1", "1.2.3 4", "-1.0.0", "+1.0.0", "1.2.٣",
                  "1234567.0.0", "1.2.3\n4", "v", "0.9.x"] {
            check(AppVersion(s) == nil, "update version rejected: \(s.debugDescription)")
        }
        check(v("0.8.1") < v("0.8.10"), "update version 0.8.1 < 0.8.10")
        check(v("0.8.10") < v("0.9.0"), "update version 0.8.10 < 0.9.0")
        check(v("0.99.99") < v("1.0.0"), "update version 0.99.99 < 1.0.0")
        check(v("0.9.0") == v("v0.9.0") && !(v("0.9.0") < v("0.9.0")), "update version equal")
        check(v("0.10.0") > v("0.9.9"), "update version 0.10.0 > 0.9.9")

        // --- when the button shows
        check(UpdateDecision.shouldShow(current: v("0.9.0"), offered: v("0.9.1")), "update shown: newer")
        check(!UpdateDecision.shouldShow(current: v("0.9.0"), offered: v("0.9.0")), "update hidden: same version")
        check(!UpdateDecision.shouldShow(current: v("0.9.1"), offered: v("0.9.0")), "update hidden: older (rollback)")
        check(!UpdateDecision.shouldShow(current: nil, offered: v("9.9.9")), "update hidden: own version unknown")
        let t0 = Date(timeIntervalSince1970: 2_000_000_000)
        check(!UpdateDecision.shouldAutoCheck(enabled: false, last: nil, now: t0), "auto check off: never")
        check(UpdateDecision.shouldAutoCheck(enabled: true, last: nil, now: t0), "auto check: first time")
        check(!UpdateDecision.shouldAutoCheck(enabled: true, last: t0, now: t0 + 3600), "auto check: not after 1 hour")
        check(UpdateDecision.shouldAutoCheck(enabled: true, last: t0, now: t0 + 6 * 3600), "auto check: after 6 hours")
        check(UpdateDecision.shouldAutoCheck(enabled: true, last: t0, now: t0 - 60), "auto check: clock set back")

        // --- the release address rules
        let rel = "https://github.com/playciber14-maker/soundquar/releases/download/v0.9.1/SoundQuar_0.9.1_macOS_arm64.zip"
        check(UpdateConfig.isReleaseURL(URL(string: rel)!), "update url: release file allowed")
        for bad in ["http://github.com/playciber14-maker/soundquar/releases/download/v1/a.zip",
                    "https://evil.com/playciber14-maker/soundquar/releases/download/v1/a.zip",
                    "https://github.com/someone/soundquar/releases/download/v1/a.zip",
                    "https://github.com/playciber14-maker/soundquar-win/releases/download/v1/a.zip",
                    "https://github.com/playciber14-maker/soundquar/releases/download/../../x/a.zip",
                    "https://github.com/playciber14-maker/soundquar/releases/download/%2e%2e/a.zip",
                    "https://github.com:8443/playciber14-maker/soundquar/releases/download/v1/a.zip",
                    "https://user@github.com/playciber14-maker/soundquar/releases/download/v1/a.zip",
                    "https://github.com/playciber14-maker/soundquar/releases/download/",
                    "file:///playciber14-maker/soundquar/releases/download/v1/a.zip"] {
            check(!UpdateConfig.isReleaseURL(URL(string: bad)!), "update url rejected: \(bad)")
        }
        check(UpdateConfig.publicKey(UpdateConfig.publicKeyBase64) != nil, "update: the built-in public key is valid")
        check(UpdateConfig.publicKey("") == nil && UpdateConfig.publicKey("AAAA") == nil, "update: a broken key is refused")
        #if !UPDATE_TEST
        // a normal build ignores the test override and never accepts local files
        setenv("SQ_UPDATE_MANIFEST", "http://127.0.0.1:9/latest.json", 1)
        setenv("SQ_UPDATE_PUBKEY", Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString(), 1)
        check(UpdateConfig.effectiveManifestURL == UpdateConfig.manifestURL, "update: no address override in a normal build")
        check(UpdateConfig.effectivePublicKey?.rawRepresentation == UpdateConfig.publicKey(UpdateConfig.publicKeyBase64)?.rawRepresentation,
              "update: no key override in a normal build")
        check(!UpdateConfig.isAllowedDownload(URL(string: "http://127.0.0.1:9/a.zip")!), "update: no local files in a normal build")
        check(!UpdateConfig.isTestBuild, "update: a normal build is not a test build")
        unsetenv("SQ_UPDATE_MANIFEST"); unsetenv("SQ_UPDATE_PUBKEY")
        #endif

        // --- the manifest
        let key = Curve25519.Signing.PrivateKey(), other = Curve25519.Signing.PrivateKey()
        func signed(_ version: String, _ sha: String, _ size: Int, by k: Curve25519.Signing.PrivateKey) -> String {
            (try! k.signature(for: UpdateSignature.message(version: v(version), sha256: sha, size: size))).base64EncodedString()
        }
        let sha = String(repeating: "ab", count: 32)
        func manifest(version: String = "0.9.1", url: String = rel, sha256: Any = sha, size: Any = 1234, sig: Any? = nil,
                      extra: [String: Any] = [:], macExtra: [String: Any] = [:], mac: Bool = true, notes: Any = "Что нового") -> Data {
            var m: [String: Any] = ["url": url, "sha256": sha256, "size": size,
                                    "signature": sig ?? signed(AppVersion(version) == nil ? "0.0.1" : version, sha, 1234, by: key)]
            m.merge(macExtra) { $1 }
            var platforms: [String: Any] = ["windows-x86_64": ["url": "https://x/y.exe", "signature": "minisign..."]]
            if mac { platforms["darwin-aarch64"] = m }
            var root: [String: Any] = ["version": version, "notes": notes, "pub_date": "2026-12-16T00:00:00Z", "platforms": platforms]
            root.merge(extra) { $1 }
            return try! JSONSerialization.data(withJSONObject: root)
        }
        func parseError(_ d: Data) -> UpdateManifestError? {
            do { _ = try UpdateManifest.parse(d, allowURL: UpdateConfig.isReleaseURL); return nil } catch { return error as? UpdateManifestError }
        }
        let good = try? UpdateManifest.parse(manifest(), allowURL: UpdateConfig.isReleaseURL)
        check(good?.version == v("0.9.1") && good?.size == 1234 && good?.sha256 == sha && good?.notes == "Что нового" && good?.url.absoluteString == rel,
              "manifest: parsed")
        check(good.map { UpdateSignature.isValid($0, key: key.publicKey) } == true, "manifest: signature valid with our key")
        check((try? UpdateManifest.parse(manifest(extra: ["future": [1, 2], "x": NSNull()], macExtra: ["arch": "arm64"]),
                                          allowURL: UpdateConfig.isReleaseURL)) != nil, "manifest: extra fields ignored")
        check((try? UpdateManifest.parse(manifest(sha256: sha.uppercased()), allowURL: UpdateConfig.isReleaseURL))?.sha256 == sha,
              "manifest: upper-case hash accepted as the same")
        check((try? UpdateManifest.parse(manifest(notes: 5), allowURL: UpdateConfig.isReleaseURL))?.notes == "", "manifest: odd notes become empty")
        let longNotes = (try? UpdateManifest.parse(manifest(notes: String(repeating: "я", count: 9000)), allowURL: UpdateConfig.isReleaseURL))?.notes
        check(longNotes?.count == UpdateManifest.maxNotes, "manifest: notes cut to \(UpdateManifest.maxNotes)")
        check(parseError(Data()) == .notJSON, "manifest: empty file")
        check(parseError(Data("{\"version\": \"0.9.1\", \"platf".utf8)) == .notJSON, "manifest: broken JSON")
        check(parseError(Data("[1,2]".utf8)) == .notJSON, "manifest: not an object")
        check(parseError(Data("<html>Not Found</html>".utf8)) == .notJSON, "manifest: an HTML page")
        check(parseError(Data("{}".utf8)) == .noVersion, "manifest: empty object")
        check(parseError(manifest(version: "0.9.1-beta")) == .badVersion, "manifest: pre-release refused")
        check(parseError(manifest(version: "latest")) == .badVersion, "manifest: version text refused")
        check(parseError(manifest(mac: false)) == .noPlatform, "manifest: no Mac entry (Windows only)")
        check(parseError(Data("{\"version\":\"0.9.1\"}".utf8)) == .noPlatform, "manifest: no platforms")
        check(parseError(manifest(url: "http://github.com/playciber14-maker/soundquar/releases/download/v1/a.zip")) == .badURL, "manifest: http refused")
        check(parseError(manifest(url: "https://evil.example/a.zip")) == .badURL, "manifest: other host refused")
        check(parseError(manifest(url: "not a url at all")) == .badURL, "manifest: broken url")
        check(parseError(manifest(sha256: "abc")) == .badHash, "manifest: short hash")
        check(parseError(manifest(sha256: String(repeating: "zz", count: 32))) == .badHash, "manifest: not hex")
        check(parseError(manifest(sha256: 5)) == .badHash, "manifest: hash not text")
        for s in [0, -5, "12", true, 12.5, 5_000_000_000] as [Any] { check(parseError(manifest(size: s)) == .badSize, "manifest: bad size \(s)") }
        check(parseError(manifest(sig: "")) == .badSignature, "manifest: empty signature")
        check(parseError(manifest(sig: "not base64!!")) == .badSignature, "manifest: signature not base64")
        check(parseError(manifest(sig: Data(count: 10).base64EncodedString())) == .badSignature, "manifest: short signature")
        check(parseError(Data(count: UpdateManifest.maxManifestBytes + 1)) == .tooBig, "manifest: too big")

        // --- the signature covers the version, the hash and the size
        if let o = good {
            func with(version: String? = nil, sha256: String? = nil, size: Int? = nil, sig: Data? = nil) -> UpdateOffer {
                UpdateOffer(version: version.map(v) ?? o.version, notes: o.notes, url: o.url, sha256: sha256 ?? o.sha256, size: size ?? o.size, signature: sig ?? o.signature)
            }
            check(!UpdateSignature.isValid(o, key: other.publicKey), "signature: another key refused")
            check(!UpdateSignature.isValid(with(version: "0.9.2"), key: key.publicKey), "signature: version swapped refused")
            check(!UpdateSignature.isValid(with(sha256: String(repeating: "cd", count: 32)), key: key.publicKey), "signature: hash swapped refused")
            check(!UpdateSignature.isValid(with(size: 1235), key: key.publicKey), "signature: size swapped refused")
            check(!UpdateSignature.isValid(with(sig: Data(count: 64)), key: key.publicKey), "signature: zero signature refused")
            check(!UpdateSignature.isValid(with(sig: Data()), key: key.publicKey), "signature: empty signature refused")
            var flipped = o.signature; flipped[3] ^= 1
            check(!UpdateSignature.isValid(with(sig: flipped), key: key.publicKey), "signature: one changed bit refused")
        }

        // --- the downloaded file, unpacking, the app inside, the swap: in a temporary folder only
        guard let work = try? UpdateInstaller.makeWorkFolder() else { check(false, "update: no temporary folder"); return }
        defer { try? fm.removeItem(at: work) }
        let bundleID = "com.local.soundquar.selftest"

        func makeApp(_ dir: URL, version: String, id: String = bundleID, name: String = "SoundQuar.app") -> URL {
            let app = dir.appendingPathComponent(name)
            try? fm.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            try? fm.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent("Contents/MacOS/SoundQuar").path)
            let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleExecutable": "SoundQuar", "CFBundleShortVersionString": version,
                                        "CFBundleVersion": version, "CFBundlePackageType": "APPL", "CFBundleName": "SoundQuar"]
            (plist as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"), atomically: true)
            UpdateInstaller.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
            return app
        }
        var n = 0
        /// A zip with the given apps and its offer, signed by `by`.
        func pack(_ versions: [String], offered: String, id: String = bundleID, by k: Curve25519.Signing.PrivateKey = key,
                  tamper: ((URL) -> Void)? = nil, raw: Data? = nil) -> (URL, UpdateOffer) {
            n += 1
            let dir = work.appendingPathComponent("src\(n)"); try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (i, ver) in versions.enumerated() { let a = makeApp(dir, version: ver, id: id, name: i == 0 ? "SoundQuar.app" : "Other\(i).app"); tamper?(a) }
            let zip = work.appendingPathComponent("u\(n).zip")
            if let raw { try? raw.write(to: zip) } else { UpdateInstaller.run("/usr/bin/ditto", ["-c", "-k", dir.path, zip.path]) }
            let d = (try? UpdateSignature.digest(of: zip)) ?? (sha256: "", size: 0)
            let sig = try! k.signature(for: UpdateSignature.message(version: v(offered), sha256: d.sha256, size: d.size))
            return (zip, UpdateOffer(version: v(offered), notes: "", url: URL(string: rel)!, sha256: d.sha256, size: d.size, signature: sig))
        }
        let installer = UpdateInstaller(key: key.publicKey, bundleID: bundleID, current: v("0.9.0"))
        func prepError(_ z: URL, _ o: UpdateOffer, _ i: UpdateInstaller = installer) -> UpdateError? {
            let f = work.appendingPathComponent("p\(UUID().uuidString.prefix(6))"); try? fm.createDirectory(at: f, withIntermediateDirectories: true)
            do { _ = try i.prepare(zip: z, offer: o, in: f); return nil } catch { return error as? UpdateError ?? .badArchive }
        }

        let (zipOK, offerOK) = pack(["0.9.1"], offered: "0.9.1")
        let prepFolder = work.appendingPathComponent("prep"); try? fm.createDirectory(at: prepFolder, withIntermediateDirectories: true)
        let prepared = try? installer.prepare(zip: zipOK, offer: offerOK, in: prepFolder)
        check(prepared.flatMap { NSDictionary(contentsOf: $0.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String } == "0.9.1",
              "update prepare: good zip unpacked")
        check(UpdateInstaller(key: other.publicKey, bundleID: bundleID, current: v("0.9.0")).prepareFails(zipOK, offerOK, prepError) == .badSignature,
              "update prepare: another key refused")
        // the file changed after signing (one byte), cut short, or with bytes added
        let bytes = (try? Data(contentsOf: zipOK)) ?? Data()
        let tampered = work.appendingPathComponent("tampered.zip")
        var t = bytes; t[t.count / 2] ^= 0xff; try? t.write(to: tampered)
        check(prepError(tampered, offerOK) == .badSignature, "update prepare: a changed file refused")
        let cut = work.appendingPathComponent("cut.zip"); try? bytes.prefix(bytes.count - 100).write(to: cut)
        check(prepError(cut, offerOK) == .incomplete, "update prepare: an interrupted download refused")
        let longer = work.appendingPathComponent("longer.zip"); try? (bytes + Data([1, 2, 3])).write(to: longer)
        check(prepError(longer, offerOK) == .badSignature, "update prepare: a longer file refused")
        check(prepError(zipOK, UpdateOffer(version: offerOK.version, notes: "", url: offerOK.url, sha256: offerOK.sha256, size: offerOK.size,
                                             signature: Data())) == .badSignature, "update prepare: empty signature refused")
        // rollback: an older version (honestly signed) is not installed
        let (zipOld, offerOld) = pack(["0.8.9"], offered: "0.8.9")
        check(prepError(zipOld, offerOld) == .notNewer, "update prepare: an older version refused")
        let (zipSame, offerSame) = pack(["0.9.0"], offered: "0.9.0")
        check(prepError(zipSame, offerSame) == .notNewer, "update prepare: the same version refused")
        // the app inside must be ours and of the offered version
        let (zipMismatch, offerMismatch) = pack(["0.8.9"], offered: "0.9.1")
        func wrongApp(_ e: UpdateError?) -> Bool { if case .wrongApp = e { return true }; return false }
        check(wrongApp(prepError(zipMismatch, offerMismatch)), "update prepare: an old app under a new number refused")
        let (zipOtherID, offerOtherID) = pack(["0.9.1"], offered: "0.9.1", id: "com.someone.else")
        check(wrongApp(prepError(zipOtherID, offerOtherID)), "update prepare: another app refused")
        let (zipTwo, offerTwo) = pack(["0.9.1", "0.9.1"], offered: "0.9.1")
        check(wrongApp(prepError(zipTwo, offerTwo)), "update prepare: two apps refused")
        let (zipBroken, offerBroken) = pack(["0.9.1"], offered: "0.9.1") { app in
            try? Data("changed after signing".utf8).write(to: app.appendingPathComponent("Contents/Resources-extra.txt"))
            if let h = FileHandle(forUpdatingAtPath: app.appendingPathComponent("Contents/MacOS/SoundQuar").path) {
                h.seekToEndOfFile(); h.write(Data([0])); h.closeFile()
            }
        }
        check(wrongApp(prepError(zipBroken, offerBroken)), "update prepare: an app with a broken signature refused")
        let (zipJunk, offerJunk) = pack([], offered: "0.9.1", raw: Data("this is not a zip".utf8))
        check(prepError(zipJunk, offerJunk) == .badArchive, "update prepare: a signed file that is not a zip refused")

        // --- the place of the running app
        let placeDir = work.appendingPathComponent("place"); try? fm.createDirectory(at: placeDir, withIntermediateDirectories: true)
        let target = makeApp(placeDir, version: "0.9.0")
        check(InstallPlace.check(target) == .ok, "install place: a writable folder")
        check(InstallPlace.check(placeDir) == .notAnApp, "install place: not an .app")
        check(InstallPlace.check(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/ABC/d/SoundQuar.app")) == .translocated,
              "install place: App Translocation")
        check(!InstallPlace.translocated.message.isEmpty && InstallPlace.notWritable("/x").message.contains("/x"), "install place: messages")

        // --- the swap: the new app takes the old one's place, nothing else is left
        if let prepared {
            do {
                try UpdateInstaller.replace(target: target, with: prepared)
                let ver = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
                check(ver == "0.9.1", "update replace: the new version is in place (\(ver ?? "nil"))")
                let left = (try? fm.contentsOfDirectory(atPath: placeDir.path)) ?? []
                check(left == ["SoundQuar.app"], "update replace: no leftovers (\(left))")
                check(UpdateInstaller.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path]) == 0, "update replace: signature intact")
            } catch {
                check(false, "update replace failed: \(error)")
            }
        } else { check(false, "update replace: nothing prepared") }
        // a folder without write access: a clear message, the app untouched
        let roDir = work.appendingPathComponent("readonly"); try? fm.createDirectory(at: roDir, withIntermediateDirectories: true)
        let roApp = makeApp(roDir, version: "0.9.0")
        let (zip2, offer2) = pack(["0.9.1"], offered: "0.9.1")
        let prep2 = work.appendingPathComponent("prep2"); try? fm.createDirectory(at: prep2, withIntermediateDirectories: true)
        let newApp2 = try? installer.prepare(zip: zip2, offer: offer2, in: prep2)
        chmod(roDir.path, 0o555)
        check(InstallPlace.check(roApp) == .notWritable(roDir.path), "install place: a read-only folder")
        var roError: UpdateError?
        if let newApp2 { do { try UpdateInstaller.replace(target: roApp, with: newApp2) } catch { roError = error as? UpdateError } }
        check(roError == .place(.notWritable(roDir.path)), "update replace: read-only folder refused (\(String(describing: roError)))")
        check(NSDictionary(contentsOf: roApp.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String == "0.9.0",
              "update replace: the app in a read-only folder is untouched")
        chmod(roDir.path, 0o755)

        // --- the controller: the setting, the schedule, what a check shows (its own setting, a pretend GitHub)
        var answer: () throws -> Data = { manifest(version: "0.9.1") }
        var on = true
        let c = UpdateController(current: v("0.9.0"), key: key.publicKey, fetch: { try answer() })
        c.isEnabled = { on }; c.saveEnabled = { on = $0 }
        c.loadLater = { nil }; c.saveLater = { _ in }; c.loadTold = { nil }; c.saveTold = { _ in }
        func await_(_ f: @escaping @MainActor () async -> Void) {
            var done = false
            Task { @MainActor in await f(); done = true }
            let end = Date().addingTimeInterval(5)
            while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        }
        on = false
        await_ { await c.tick(now: t0) }
        check(c.fetches == 0 && c.offer == nil, "update controller: switched off, no automatic check")
        on = true
        await_ { await c.tick(now: t0) }
        check(c.fetches == 1 && c.offer?.version == v("0.9.1"), "update controller: on, the newer version shown")
        check(c.manualResult == nil, "update controller: an automatic check says nothing")
        await_ { await c.tick(now: Date().addingTimeInterval(3600)) }
        check(c.fetches == 1, "update controller: no second check within 6 hours")
        answer = { manifest(version: "0.9.0") }
        await_ { await c.check(manual: true) }
        check(c.offer == nil && c.manualResult == "Установлена последняя версия.", "update controller: same version hides the button")
        answer = { throw UpdateError.network }
        await_ { await c.check(manual: false) }
        check(c.manualResult == "Установлена последняя версия." && c.offer == nil, "update controller: a network error stays silent")
        await_ { await c.check(manual: true) }
        check(c.manualResult == UpdateError.network.errorDescription, "update controller: a manual check reports the network error")
        answer = { throw UpdateError.httpStatus(404) }
        await_ { await c.check(manual: true) }
        check(c.offer == nil && c.manualResult == UpdateController.noUpdatesText, "update controller: no latest.json in the release (404) is not an error")
        answer = { throw UpdateError.httpStatus(500) }
        await_ { await c.check(manual: true) }
        check(c.manualResult == UpdateError.httpStatus(500).errorDescription, "update controller: a server error is reported")
        answer = { manifest(mac: false) }
        await_ { await c.check(manual: true) }
        check(c.offer == nil && c.manualResult == "Установлена последняя версия.", "update controller: a release without a Mac file shows nothing")
        answer = { Data("garbage".utf8) }
        await_ { await c.check(manual: false) }
        check(c.offer == nil, "update controller: a broken manifest shows nothing")
        on = false
        let before = c.fetches
        answer = { manifest(version: "0.9.5") }
        await_ { await c.check(manual: true) }
        check(c.fetches == before + 1 && c.offer?.version == v("0.9.5"), "update controller: 'Check now' works with the setting off")
        c.setEnabled(false)
        check(!on && c.offer == nil, "update controller: switching off hides the button")
        let unknown = UpdateController(current: nil, key: key.publicKey, fetch: { manifest(version: "9.9.9") })
        unknown.isEnabled = { true }
        unknown.loadLater = { nil }
        await_ { await unknown.check(manual: false) }
        check(unknown.fetches == 0 && unknown.offer == nil, "update controller: unknown own version, no check")

        // --- the card and the notification (0.16.0): a pretend clock, a pretend disk, a window that can be seen or not
        var clock = t0, later: String?, told: String?, seen = true, tells: [String] = [], untells = 0
        let r = UpdateController(current: v("0.9.0"), key: key.publicKey, fetch: { try answer() })
        r.isEnabled = { true }; r.saveEnabled = { _ in }
        r.clock = { clock }; r.isSeen = { seen }; r.tell = { tells.append($0.version.description) }; r.untell = { untells += 1 }
        r.loadLater = { later }; r.saveLater = { later = $0 }; r.loadTold = { told }; r.saveTold = { told = $0 }
        answer = { manifest(version: "0.9.0") }
        await_ { await r.check(manual: false) }
        check(!r.card && tells.isEmpty, "update card: nothing new, no card")
        answer = { manifest(version: "0.9.1") }
        await_ { await r.check(manual: false) }
        check(r.card && tells.isEmpty, "update card: it comes with the new version; a window in sight needs no notification")
        r.later()
        check(!r.card && r.offer != nil && later != nil, "update card: 'later' puts it away, the button at the top stays")
        clock += 23 * 3600
        await_ { await r.check(manual: false) }
        check(!r.card, "update card: 23 hours later it is still away")
        let next = UpdateController(current: v("0.9.0"), key: key.publicKey, fetch: { try answer() })     // the app was started again
        next.clock = { clock }; next.loadLater = { later }; next.saveLater = { later = $0 }; next.loadTold = { told }; next.saveTold = { told = $0 }
        await_ { await next.check(manual: false) }
        check(!next.card && next.offer != nil, "update card: a restart does not bring it back early")
        clock += 3600 + 1
        await_ { await r.check(manual: false) }
        check(r.card, "update card: a day later it is back")
        r.later()
        answer = { manifest(version: "0.9.2") }
        await_ { await r.check(manual: false) }
        check(r.card, "update card: a newer version does not wait for the day to pass")
        seen = false
        r.later()
        await_ { await r.check(manual: false) }
        check(tells.isEmpty, "update notice: a version put off is not told about")
        r.showCard()
        check(r.card && later == nil && tells == ["0.9.2"] && told == "0.9.2", "update notice: a hidden window, so the system tells (\(tells))")
        await_ { await r.check(manual: false) }
        await_ { await r.check(manual: false) }
        check(tells == ["0.9.2"], "update notice: once for each version")
        answer = { manifest(version: "0.9.3") }
        await_ { await r.check(manual: false) }
        check(tells == ["0.9.2", "0.9.3"], "update notice: the next version is told about again")
        let u = untells
        r.setEnabled(false)
        check(!r.card && r.offer == nil && untells == u + 1, "update card: 'check for updates' off takes everything away")
        // a day passes while the app runs: nobody asks GitHub, the card comes by itself
        let soon = UpdateController(current: v("0.9.0"), key: key.publicKey, fetch: { manifest(version: "0.9.1") })
        var disk: String? = UpdateLater(v("0.9.1"), now: Date().addingTimeInterval(1 - UpdateLater.pause)).json
        soon.loadLater = { disk }; soon.saveLater = { disk = $0 }; soon.loadTold = { nil }; soon.saveTold = { _ in }
        await_ { await soon.check(manual: false) }
        check(!soon.card, "update card: put off for one more second")
        pump(4) { soon.card }
        check(soon.card && soon.fetches == 1, "update card: then it comes by itself")
        let off = UpdateLater(v("1.2.0"), now: t0)
        check(off.left(for: v("1.2.0"), now: t0.addingTimeInterval(-7200)) == nil, "update card: a clock set back does not hide it for longer")
        check(UpdateLater(json: off.json) == off && UpdateLater(json: "{}") == nil && UpdateLater(json: nil) == nil, "update card: what is kept on the disk")
        check(UpdateCard.news("Что нового в 1.0:\n• Раз\n• Два\n") == "• Раз\n• Два" && UpdateCard.news("Одна строка") == "Одна строка" && UpdateCard.news(" \n") == "", "update card: its own heading instead of the one in the notes")
    }
}

private extension UpdateInstaller {
    func prepareFails(_ z: URL, _ o: UpdateOffer, _ f: (URL, UpdateOffer, UpdateInstaller) -> UpdateError?) -> UpdateError? { f(z, o, self) }
}
