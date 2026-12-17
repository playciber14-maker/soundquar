import Foundation

/// What the manifest offers for this Mac: checked, but not yet trusted (the signature is checked on the downloaded file).
struct UpdateOffer: Equatable, Sendable {
    let version: AppVersion
    let notes: String
    let url: URL
    let sha256: String          // 64 lowercase hex digits
    let size: Int
    let signature: Data         // 64 bytes, Ed25519

    static func == (a: UpdateOffer, b: UpdateOffer) -> Bool {
        a.version == b.version && a.url == b.url && a.sha256 == b.sha256 && a.size == b.size && a.signature == b.signature && a.notes == b.notes
    }
}

enum UpdateManifestError: Error, Equatable {
    case tooBig, notJSON, noVersion, badVersion, noPlatform, badURL, badHash, badSize, badSignature
}

/// `latest.json` of a release, in Tauri's updater format, shared with the Windows app:
/// {"version": "0.9.1", "notes": "...", "pub_date": "...", "platforms": {
///    "darwin-aarch64": {"url": ".../SoundQuar_0.9.1_macOS_arm64.zip", "signature": "<base64 Ed25519>", "sha256": "<hex>", "size": 123},
///    "windows-x86_64": {"url": "...", "signature": "<minisign>"}}}
/// Unknown fields are ignored; a release without a Mac entry simply offers nothing to this app.
enum UpdateManifest {
    static let platform = "darwin-aarch64"
    static let maxManifestBytes = 256 * 1024
    static let maxFileBytes = 1024 * 1024 * 1024     // a sanity limit for the zip
    static let maxNotes = 4000

    static func parse(_ data: Data, allowURL: (URL) -> Bool = UpdateConfig.isAllowedDownload) throws -> UpdateOffer {
        guard data.count <= maxManifestBytes else { throw UpdateManifestError.tooBig }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw UpdateManifestError.notJSON }
        guard let vs = root["version"] as? String else { throw UpdateManifestError.noVersion }
        guard let version = AppVersion(vs) else { throw UpdateManifestError.badVersion }
        guard let platforms = root["platforms"] as? [String: Any], let mac = platforms[platform] as? [String: Any] else {
            throw UpdateManifestError.noPlatform
        }
        guard let us = mac["url"] as? String, let url = URL(string: us), allowURL(url) else { throw UpdateManifestError.badURL }
        guard let hash = (mac["sha256"] as? String)?.lowercased(), hash.count == 64,
              hash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw UpdateManifestError.badHash }
        // JSON numbers come as NSNumber: a whole positive number within the limit (a Bool or 12.5 is not a size)
        guard let n = mac["size"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue == n.doubleValue.rounded(), n.doubleValue > 0, n.doubleValue <= Double(maxFileBytes) else {
            throw UpdateManifestError.badSize
        }
        guard let ss = mac["signature"] as? String, let sig = Data(base64Encoded: ss), sig.count == 64 else {
            throw UpdateManifestError.badSignature
        }
        let notes = String(((root["notes"] as? String) ?? "").prefix(maxNotes))
        return UpdateOffer(version: version, notes: notes, url: url, sha256: hash, size: n.intValue, signature: sig)
    }
}
