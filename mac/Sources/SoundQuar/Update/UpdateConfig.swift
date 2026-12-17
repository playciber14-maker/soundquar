import CryptoKit
import Foundation

/// Where updates come from and the key that must have signed them.
/// The public key's secret half lives only on the developer's Mac (~/.soundquar-signing/mac-ed25519.key), never in a repository.
enum UpdateConfig {
    /// The manifest of the latest published release (GitHub's "latest" never points at drafts or pre-releases).
    static let manifestURL = URL(string: "https://github.com/playciber14-maker/soundquar/releases/latest/download/latest.json")!
    /// Update files may only come from releases of this repository.
    static let downloadHost = "github.com"
    static let downloadPathPrefix = "/playciber14-maker/soundquar/releases/download/"
    /// Ed25519 public key (raw, base64) that signs Mac updates.
    static let publicKeyBase64 = "tkmr+TelIRTY7trl/6k7zAXK/Bd+FuaXmySsRwbHXio="

    static func publicKey(_ base64: String) -> Curve25519.Signing.PublicKey? {
        guard let raw = Data(base64Encoded: base64), raw.count == 32 else { return nil }
        return try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
    }

    /// A release file address: https, github.com, this repository's releases, no tricks in the path.
    static func isReleaseURL(_ u: URL) -> Bool {
        guard u.scheme == "https", u.host?.lowercased() == downloadHost, u.port == nil, u.user == nil, u.password == nil else { return false }
        let path = u.path
        return path.hasPrefix(downloadPathPrefix) && !path.contains("/../") && !path.hasSuffix("/..") && !path.contains("%2e") && !path.contains("%2E")
            && path.count > downloadPathPrefix.count
    }

    #if UPDATE_TEST
    // A TEST build only (scripts/build-app.sh with SQ_TEST_BUILD=1 sets the UPDATE_TEST flag; the normal build has none
    // of this): the manifest and the key can be replaced through the environment, and files may come from 127.0.0.1.
    static var effectiveManifestURL: URL {
        if let s = ProcessInfo.processInfo.environment["SQ_UPDATE_MANIFEST"], let u = URL(string: s), isLocalTestURL(u) { return u }
        return manifestURL
    }
    static var effectivePublicKey: Curve25519.Signing.PublicKey? {
        publicKey(ProcessInfo.processInfo.environment["SQ_UPDATE_PUBKEY"] ?? publicKeyBase64)
    }
    static func isAllowedDownload(_ u: URL) -> Bool { isReleaseURL(u) || isLocalTestURL(u) }
    static func isLocalTestURL(_ u: URL) -> Bool { u.scheme == "http" && u.host == "127.0.0.1" }
    static let isTestBuild = true
    #else
    static var effectiveManifestURL: URL { manifestURL }
    static var effectivePublicKey: Curve25519.Signing.PublicKey? { publicKey(publicKeyBase64) }
    static func isAllowedDownload(_ u: URL) -> Bool { isReleaseURL(u) }
    static let isTestBuild = false
    #endif
}
