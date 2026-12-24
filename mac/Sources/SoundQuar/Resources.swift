import CoreText
import Foundation

/// Locates bundled resources (bridge.js, themes/*.css).
/// In a built .app they live in Contents/Resources; during `swift run`
/// we fall back to the ./Resources folder of the project.
enum AppResources {
    static func url(_ relativePath: String) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent(relativePath))
        }
        if let env = ProcessInfo.processInfo.environment["CUMULUS_RESOURCES"] {
            candidates.append(URL(fileURLWithPath: env).appendingPathComponent(relativePath))
        }
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent("Resources").appendingPathComponent(relativePath))
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    static func string(_ relativePath: String) -> String? {
        guard let u = url(relativePath) else { return nil }
        return try? String(contentsOf: u, encoding: .utf8)
    }

    /// Fonts shipped with the app (Resources/fonts), available to this app only.
    static let bundledFonts = ["fonts/UnifrakturMaguntia-Book.ttf", "fonts/PixelifySans.ttf",
                               "fonts/MarckScript-Regular.ttf", "fonts/FiraSansCondensed-Regular.ttf", "fonts/FiraSansCondensed-SemiBold.ttf"]

    @discardableResult
    static func registerFonts() -> Int {
        var ok = 0
        for f in bundledFonts {
            guard let u = url(f) else { continue }
            var err: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(u as CFURL, .process, &err) { ok += 1 }
            else if let e = err?.takeRetainedValue(), CFErrorGetCode(e) == CTFontManagerError.alreadyRegistered.rawValue { ok += 1 }
        }
        return ok
    }
}
