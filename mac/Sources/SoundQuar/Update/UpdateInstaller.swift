import CryptoKit
import Darwin
import Foundation

/// Why an update was not installed. The app itself always stays as it was.
enum UpdateError: Error, Equatable, LocalizedError {
    case network, httpStatus(Int), incomplete, tooBig, badSignature, badArchive, wrongApp(String), notNewer
    case place(InstallPlace), replaceFailed(String), noKey

    var errorDescription: String? {
        switch self {
        case .network: return "Нет связи с GitHub. Проверь интернет и попробуй ещё раз."
        case .httpStatus(let c): return "GitHub ответил ошибкой \(c). Попробуй позже."
        case .incomplete: return "Загрузка оборвалась. Попробуй ещё раз."
        case .tooBig: return "Файл обновления больше, чем указано в описании. Обновление не установлено."
        case .badSignature: return "Подпись обновления не прошла проверку. Обновление не установлено."
        case .badArchive: return "Архив обновления повреждён. Обновление не установлено."
        case .wrongApp(let why): return "В архиве не то приложение (\(why)). Обновление не установлено."
        case .notNewer: return "Предложенная версия не новее установленной. Обновление не установлено."
        case .place(let p): return p.message
        case .replaceFailed(let why): return "Не удалось заменить приложение: \(why). Текущая версия не тронута."
        case .noKey: return "В приложении нет ключа проверки обновлений."
        }
    }
}

/// Can the running app be replaced where it is?
enum InstallPlace: Equatable {
    case ok, notAnApp, translocated, readOnlyVolume, notWritable(String)

    static func check(_ bundle: URL, fm: FileManager = .default) -> InstallPlace {
        guard bundle.pathExtension == "app" else { return .notAnApp }
        // Opened straight from a download, macOS runs a read-only copy from a random place ("App Translocation")
        if bundle.path.contains("/AppTranslocation/") { return .translocated }
        if (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true { return .readOnlyVolume }
        let parent = bundle.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path), fm.isWritableFile(atPath: bundle.path) else { return .notWritable(parent.path) }
        return .ok
    }

    var message: String {
        switch self {
        case .ok: return ""
        case .notAnApp: return "Обновлять можно только собранное приложение SoundQuar.app."
        case .translocated: return "macOS запустил SoundQuar из временной папки. Перемести SoundQuar.app в «Программы», запусти оттуда и нажми «Обновить» снова."
        case .readOnlyVolume: return "SoundQuar запущен с диска только для чтения. Скопируй его в «Программы» и запусти оттуда."
        case .notWritable(let dir): return "Нет прав на запись в «\(dir)». Обнови вручную: скачай новую версию с GitHub."
        }
    }
}

/// Download, check, unpack and swap in a new SoundQuar.app. Nothing here touches the running app until `replace`,
/// and `replace` swaps in one step (the old copy stays if anything fails before).
struct UpdateInstaller: Sendable {
    let key: Curve25519.Signing.PublicKey
    let bundleID: String
    let current: AppVersion

    // MARK: Download

    /// The manifest: no cookies, no cache, no token, nothing about the user.
    static func fetchManifest(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral, delegate: HTTPSOnlyRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: req) } catch { throw UpdateError.network }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw UpdateError.httpStatus(code) }
        return data
    }

    /// Downloads the update file into `folder` (a fresh temporary folder), reporting 0...1.
    func download(_ offer: UpdateOffer, into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let dest = folder.appendingPathComponent("update.zip")
        try await FileDownload(url: offer.url, expected: offer.size, dest: dest, progress: progress).run()
        return dest
    }

    // MARK: Check and unpack

    /// Checks the downloaded zip against the signed manifest entry, unpacks it and checks the app inside.
    /// Returns the unpacked SoundQuar.app (inside `folder`).
    func prepare(zip: URL, offer: UpdateOffer, in folder: URL) throws -> URL {
        guard offer.version > current else { throw UpdateError.notNewer }
        try UpdateSignature.verify(file: zip, offer: offer, key: key)
        removeQuarantine(zip)
        let out = folder.appendingPathComponent("unpacked", isDirectory: true)
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path]) == 0 else { throw UpdateError.badArchive }
        let apps = ((try? FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "app" }
        guard apps.count == 1, let app = apps.first else { throw UpdateError.wrongApp("ожидалось одно приложение") }
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any] else {
            throw UpdateError.wrongApp("нет Info.plist")
        }
        guard info["CFBundleIdentifier"] as? String == bundleID else { throw UpdateError.wrongApp("другой идентификатор") }
        guard (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init) == offer.version else {
            throw UpdateError.wrongApp("версия внутри не совпадает")
        }
        removeQuarantine(app, recursive: true)
        guard Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
            throw UpdateError.wrongApp("подпись приложения нарушена")
        }
        return app
    }

    // MARK: Swap

    /// Puts `newApp` in place of `target` in one step (rename swap on the same folder), then removes the old copy.
    static func replace(target: URL, with newApp: URL, fm: FileManager = .default) throws {
        let place = InstallPlace.check(target, fm: fm)
        guard place == .ok else { throw UpdateError.place(place) }
        let staged = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.deletingPathExtension().lastPathComponent)-update-\(UUID().uuidString.prefix(8)).app")
        do { try fm.moveItem(at: newApp, to: staged) } catch { throw UpdateError.replaceFailed("не удалось положить новую версию рядом") }
        let rc = staged.path.withCString { a in target.path.withCString { b in renamex_np(a, b, UInt32(RENAME_SWAP)) } }
        guard rc == 0 else {
            let why = String(cString: strerror(errno))
            try? fm.removeItem(at: staged)
            throw UpdateError.replaceFailed(why)
        }
        try? fm.removeItem(at: staged)            // now the old version
    }

    /// Starts the app at `app` once this process (`pid`) has quit. The path and pid are arguments, never part of the script.
    static func relaunch(app: URL, pid: Int32, args: [String] = []) {
        let script = """
        pid="$1"; app="$2"; shift 2; n=0
        while kill -0 "$pid" 2>/dev/null && [ "$n" -lt 300 ]; do sleep 0.2; n=$((n+1)); done
        if [ "$#" -gt 0 ]; then exec /usr/bin/open -n "$app" --args "$@"; else exec /usr/bin/open -n "$app"; fi
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", String(pid), app.path] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    // MARK: Helpers

    private func removeQuarantine(_ url: URL, recursive: Bool = false) {
        removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        guard recursive, let e = FileManager.default.enumerator(atPath: url.path) else { return }
        for case let rel as String in e { removexattr(url.appendingPathComponent(rel).path, "com.apple.quarantine", XATTR_NOFOLLOW) }
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// A fresh private temporary folder for one attempt.
    static func makeWorkFolder() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("SoundQuarUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return u
    }
}

/// Redirects are followed only to https (GitHub sends release files to its download host).
final class HTTPSOnlyRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                    newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(newRequest.url?.scheme == "https" || UpdateConfig.isTestBuild ? newRequest : nil)
    }
}

/// One file download with progress, no cookies or cache, stopped as soon as it gets bigger than expected.
private final class FileDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let url: URL, expected: Int, dest: URL, progress: @Sendable (Double) -> Void
    private var handle: FileHandle?
    private var received = 0, lastReported = -1.0
    private var failure: UpdateError?
    private var continuation: CheckedContinuation<Void, Error>?

    init(url: URL, expected: Int, dest: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.url = url; self.expected = expected; self.dest = dest; self.progress = progress
    }

    func run() async throws {
        FileManager.default.createFile(atPath: dest.path, contents: nil, attributes: [.posixPermissions: 0o600])
        handle = try FileHandle(forWritingTo: dest)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 30 * 60
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            session.dataTask(with: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)).resume()
        }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 { failure = .httpStatus(code); completionHandler(.cancel); return }
        completionHandler(.allow)
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        received += data.count
        if received > expected { failure = .tooBig; dataTask.cancel(); return }
        do { try handle?.write(contentsOf: data) } catch { failure = .incomplete; dataTask.cancel(); return }
        let p = Double(received) / Double(max(expected, 1))
        if p - lastReported >= 0.01 || received == expected { lastReported = p; progress(min(p, 1)) }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                    newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(newRequest.url?.scheme == "https" || UpdateConfig.isTestBuild ? newRequest : nil)
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close(); handle = nil
        let c = continuation; continuation = nil
        if let failure { c?.resume(throwing: failure); return }
        if error != nil { c?.resume(throwing: received > 0 ? UpdateError.incomplete : UpdateError.network); return }
        if received < expected { c?.resume(throwing: UpdateError.incomplete); return }
        c?.resume()
    }
}
