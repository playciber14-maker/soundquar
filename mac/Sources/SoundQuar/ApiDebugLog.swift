import AppKit
import WebKit

/// Debug-only log of the site's own API calls: paths, parameter names and response key
/// names. No values, headers, cookies or tokens are ever received or written.
@MainActor
final class ApiDebugLog: NSObject, WKScriptMessageHandler {
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "debugApiLog") }
        set { UserDefaults.standard.set(newValue, forKey: "debugApiLog") }
    }

    static var logURL: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/SoundQuar/api-paths.log")
    }

    private var seen = Set<String>()

    /// Tells bridge.js to start reporting. Added only while the option is on.
    static func userScript() -> WKUserScript? {
        guard enabled, let hook = AppResources.string("debug-hook.js") else { return nil }
        // At document START, so the site's very first API calls are seen too. In every frame: the
        // logged-in site renders its pages (and makes their API calls) inside an embedded frame.
        // The hook itself does nothing outside soundcloud.com frames.
        return WKUserScript(source: "window.__cumulusDebugApi = true;\n" + hook,
                            injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard Self.enabled, let d = message.body as? [String: Any] else { return }
        let method = d["method"] as? String ?? "?"
        let path = d["path"] as? String ?? "?"
        let params = (d["params"] as? [String] ?? []).sorted()
        let bodyShape = d["bodyShape"] as? String
        let key = "\(method) \(path) \(params.joined(separator: ",")) \(bodyShape ?? "")"
        guard seen.insert(key).inserted else { return }          // log each call shape once

        var line: [String: Any] = [
            "method": method,
            "host": d["host"] as? String ?? "?",
            "path": path,
            "params": params,
            "status": d["status"] as? Int ?? 0,
        ]
        if let shape = d["shape"] as? String { line["shape"] = shape }
        if let b = bodyShape { line["bodyShape"] = b }          // names and value types of a request body, no values
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]),
              var text = String(data: data, encoding: .utf8) else { return }
        text += "\n"

        let url = Self.logURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 2_000_000 { return }
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
        } else {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
