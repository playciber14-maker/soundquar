import AppKit
import WebKit

enum WebViewFactory {
    static let homeURL = URL(string: "https://soundcloud.com/")!

    /// Hosts that stay inside the app (the site itself, its CDN and sign-in providers).
    static let internalHostSuffixes = [
        "soundcloud.com", "sndcdn.com", "soundcloud.cloud",
        "accounts.google.com", "google.com", "gstatic.com",
        "appleid.apple.com", "apple.com", "facebook.com",
        "recaptcha.net", "hcaptcha.com", "datadome.co",
    ]

    static func isInternal(_ url: URL?) -> Bool {
        guard let url, let host = url.host?.lowercased() else { return true } // about:blank etc.
        return internalHostSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func makeConfiguration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()              // persistent: login survives restarts
        config.mediaTypesRequiringUserActionForPlayback = [] // let the next track autoplay
        config.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        return config
    }
}
