import AppKit
import SwiftUI
import WebKit

/// Themes, accent colour and user CSS. Builds one stylesheet and injects it into the page.
@MainActor
final class ThemeManager: ObservableObject {
    static let themes: [(id: String, name: String)] = [("violet", "Violet"), ("default", "Default"), ("amoled", "AMOLED black")]
    static let defaultAccent = "#ff5500"

    static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SoundQuar", isDirectory: true)
    }
    static var customCSSURL: URL { supportDir.appendingPathComponent("custom.css") }

    @Published var theme: String { didSet { UserDefaults.standard.set(theme, forKey: "theme"); changed() } }
    /// The native design preset (Готика / Creepy cute / Классика). Not saved in preview renders.
    @Published var preset: DesignPreset {
        didSet {
            SQDesign.preset = preset
            if !AppMode.preview { UserDefaults.standard.set(preset.rawValue, forKey: "designPreset") }
            changed()
        }
    }
    @Published var hideHeader: Bool { didSet { UserDefaults.standard.set(hideHeader, forKey: "hideHeader"); changed() } }
    @Published var useAccent: Bool { didSet { UserDefaults.standard.set(useAccent, forKey: "useAccent"); changed() } }
    @Published var accent: Color { didSet { UserDefaults.standard.set(Self.hex(accent), forKey: "accentHex"); changed() } }
    @Published var customCSS: String {
        didSet {
            guard !suppressWrite else { return }
            try? customCSS.write(to: Self.customCSSURL, atomically: true, encoding: .utf8)
            lastModified = Self.modDate()
            changed()
        }
    }

    /// Called whenever the generated stylesheet changes.
    var onChange: (() -> Void)?
    private var suppressWrite = false
    private var lastModified: Date?
    private var timer: Timer?

    init() {
        let d = UserDefaults.standard
        theme = d.string(forKey: "theme") ?? "violet"
        let savedPreset = d.string(forKey: "designPreset").flatMap(DesignPreset.init(rawValue:)) ?? .defaultForNewInstalls
        preset = savedPreset
        SQDesign.preset = savedPreset
        useAccent = d.bool(forKey: "useAccent")
        hideHeader = d.object(forKey: "hideHeader") as? Bool ?? true
        accent = Color(nsColor: Self.nsColor(hex: d.string(forKey: "accentHex") ?? Self.defaultAccent))

        // Settings folder used to be called "Cumulus": move it over once.
        let oldDir = Self.supportDir.deletingLastPathComponent().appendingPathComponent("Cumulus", isDirectory: true)
        if FileManager.default.fileExists(atPath: oldDir.path), !FileManager.default.fileExists(atPath: Self.supportDir.path) {
            try? FileManager.default.moveItem(at: oldDir, to: Self.supportDir)
        }
        try? FileManager.default.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: Self.customCSSURL.path) {
            let starter = """
            /* Your own CSS for SoundCloud. Saved changes apply instantly.
               The accent colour from Settings is available as var(--cumulus-accent). */

            """
            try? starter.write(to: Self.customCSSURL, atomically: true, encoding: .utf8)
        }
        customCSS = (try? String(contentsOf: Self.customCSSURL, encoding: .utf8)) ?? ""
        lastModified = Self.modDate()

        // Poll the file so edits made in any external editor are picked up.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkFile() }
        }
    }

    private static func modDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: customCSSURL.path))?[.modificationDate] as? Date
    }

    private func checkFile() {
        let m = Self.modDate()
        guard m != lastModified else { return }
        lastModified = m
        let text = (try? String(contentsOf: Self.customCSSURL, encoding: .utf8)) ?? ""
        guard text != customCSS else { return }
        suppressWrite = true
        customCSS = text
        suppressWrite = false
        changed()
    }

    // MARK: Stylesheet

    /// The stylesheet for soundcloud.com pages: `page` for the top document, `frames` for SoundCloud's
    /// own frames (the logged-in layout draws its pages in one). Theme files put the frame part after
    /// a `/*@frames*/` line.
    func stylesheets() -> (page: String, frames: String) {
        func split(_ name: String) -> (String, String) {
            guard let t = AppResources.string("themes/\(name).css") else { return ("", "") }
            guard let r = t.range(of: "/*@frames*/") else { return (t, "") }
            return (String(t[..<r.lowerBound]), String(t[r.upperBound...]))
        }
        let accentHex = useAccent ? Self.hex(accent) : (theme == "violet" ? "#b44cf0" : Self.defaultAccent)
        var page = ":root { --cumulus-accent: \(accentHex); }\n"
        var frames = ""
        // Classic lets the user pick the site theme; gothic and creepy cute bring their own.
        let site = split(preset == .classic ? theme : preset.tokens.siteCSS)
        page += site.0 + "\n"; frames += site.1 + "\n"
        if hideHeader, let h = AppResources.string("themes/hide-header.css") { page += h + "\n" }
        if let h = AppResources.string("themes/hide-site-player.css") { page += h + "\n" }   // the app has its own player bar
        frames += "main#main { padding-bottom: 110px !important; }\n"   // room for the app's player bar inside the frame
        if useAccent && preset == .classic {
            page += """
            .playbackTimeline__progressBar { background-color: var(--cumulus-accent) !important; }
            .playbackTimeline__progressHandle { border-top-color: var(--cumulus-accent) !important; }

            """
        }
        page += customCSS
        return (page, frames)
    }

    /// The page part (kept for callers that only need the top document).
    func stylesheet() -> String { stylesheets().page }

    /// Accent used by the native shell: the user's choice, else the theme's own.
    var effectiveAccent: Color {
        if preset != .classic { return Palette.defaultAccent }  // presets keep their own colours
        if useAccent && !AppMode.preview { return accent }     // previews show each preset's own accent
        return theme == "violet" ? Palette.defaultAccent : Color(hex: 0xff5500)
    }

    private func changed() { onChange?() }

    /// Script that creates/updates <style id="cumulus-style"> and defines window.__cumulusApplyStyle.
    /// Script that keeps <style id="cumulus-style"> up to date in every soundcloud.com frame: the page
    /// part in the top document, the frame part inside SoundCloud's own frames. In the top document it
    /// also marks <html> with .sq-v2 while the logged-in layout frame is there (themes style it then).
    func userScript() -> WKUserScript {
        let css = stylesheets()
        let src = """
        (function () {
          if (!/(^|\\.)soundcloud\\.com$/.test(location.hostname)) return;
          var top = window.top === window;
          function apply(pageCSS, frameCSS) {
            var c = top ? pageCSS : frameCSS;
            var s = document.getElementById('cumulus-style');
            if (!s) { s = document.createElement('style'); s.id = 'cumulus-style';
                      (document.head || document.documentElement).appendChild(s); }
            s.textContent = c;
            if (top) {
              document.querySelectorAll('iframe').forEach(function (f) {
                try { f.contentWindow.__cumulusApplyStyle && f.contentWindow.__cumulusApplyStyle(pageCSS, frameCSS); } catch (e) {}
              });
            }
          }
          window.__cumulusApplyStyle = apply;
          apply(\(Self.jsString(css.page)), \(Self.jsString(css.frames)));
          if (top) {
            var mark = function () {
              var v2 = !!document.querySelector('iframe[class*="webiIframeV2"]');
              document.documentElement.classList.toggle('sq-v2', v2);
            };
            document.addEventListener('DOMContentLoaded', mark);
            setInterval(mark, 1000);
          }
        })();
        """
        return WKUserScript(source: src, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    func liveUpdateJS() -> String {
        let css = stylesheets()
        return "window.__cumulusApplyStyle && window.__cumulusApplyStyle(\(Self.jsString(css.page)), \(Self.jsString(css.frames)))"
    }

    private static func jsString(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]),
              let j = String(data: d, encoding: .utf8) else { return "\"\"" }
        return String(j.dropFirst().dropLast()) // strip the [ ] around the single string
    }

    // MARK: Colour helpers

    static func hex(_ c: Color) -> String {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .orange
        return String(format: "#%02x%02x%02x",
                      Int((n.redComponent * 255).rounded()),
                      Int((n.greenComponent * 255).rounded()),
                      Int((n.blueComponent * 255).rounded()))
    }

    static func nsColor(hex: String) -> NSColor {
        var h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return .orange }
        return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255,
                       green: CGFloat((v >> 8) & 255) / 255,
                       blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}
