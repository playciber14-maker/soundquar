#if UPDATE_TEST
import Foundation

/// TEST builds only (UPDATE_TEST): the whole update path without a window, for the end-to-end script.
///   `--update-e2e <report>`: check the manifest (SQ_UPDATE_MANIFEST), download, check, swap this .app, start the new one
///   with `--update-e2e-report <report>` and quit. On any failure the reason goes into <report> and the app stays.
///   `--update-e2e-report <report>`: the (new) app writes its version, path and pid into <report> and quits.
enum UpdateE2E {
    static func handle(_ args: [String]) -> Int32? {
        if let i = args.firstIndex(of: "--update-e2e-report"), args.count > i + 1 {
            let info: [String: Any] = ["result": "started", "version": AppVersion.current?.description ?? "?",
                                       "path": Bundle.main.bundleURL.path, "pid": Int(ProcessInfo.processInfo.processIdentifier)]
            write(info, to: args[i + 1])
            return 0
        }
        guard let i = args.firstIndex(of: "--update-e2e"), args.count > i + 1 else { return nil }
        let report = args[i + 1]
        let done = DispatchSemaphore(value: 0)
        var code: Int32 = 1
        Task.detached {
            do {
                try await run(report: report)
                code = 0
            } catch {
                write(["result": "failed", "error": String(describing: error),
                       "message": (error as? UpdateError)?.errorDescription ?? ""], to: report)
            }
            done.signal()
        }
        done.wait()
        return code
    }

    private static func run(report: String) async throws {
        guard let current = AppVersion.current, let key = UpdateConfig.effectivePublicKey else { throw UpdateError.noKey }
        let data = try await UpdateInstaller.fetchManifest(UpdateConfig.effectiveManifestURL)
        let offer = try UpdateManifest.parse(data)
        guard UpdateDecision.shouldShow(current: current, offered: offer.version) else { throw UpdateError.notNewer }
        let installer = UpdateInstaller(key: key, bundleID: Bundle.main.bundleIdentifier ?? "", current: current)
        let folder = try UpdateInstaller.makeWorkFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let zip = try await installer.download(offer, into: folder) { _ in }
        if let x = getxattrNames(zip) { write(["result": "progress", "zipXattrs": x], to: report + ".zip-xattrs") }
        let app = try installer.prepare(zip: zip, offer: offer, in: folder)
        let target = Bundle.main.bundleURL
        try UpdateInstaller.replace(target: target, with: app)
        write(["result": "replaced", "from": current.description, "to": offer.version.description,
               "workFolder": folder.path], to: report + ".replaced")
        UpdateInstaller.relaunch(app: target, pid: ProcessInfo.processInfo.processIdentifier, args: ["--update-e2e-report", report])
    }

    private static func getxattrNames(_ u: URL) -> [String]? {
        let n = listxattr(u.path, nil, 0, 0)
        guard n >= 0 else { return nil }
        var buf = [CChar](repeating: 0, count: n + 1)
        _ = listxattr(u.path, &buf, n, 0)
        return buf.split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
    }

    private static func write(_ obj: [String: Any], to path: String) {
        if let d = try? JSONSerialization.data(withJSONObject: obj) { try? d.write(to: URL(fileURLWithPath: path)) }
    }
}
#endif
