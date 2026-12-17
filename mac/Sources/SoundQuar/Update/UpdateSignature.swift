import CryptoKit
import Foundation

/// The signed statement of a Mac update: the platform, the version, the file's SHA-256 and size, one per line.
/// Binding the version stops an old (genuinely signed) file from being offered under a new number.
enum UpdateSignature {
    static func message(version: AppVersion, sha256: String, size: Int) -> Data {
        Data("SoundQuar update v1\n\(UpdateManifest.platform)\n\(version)\n\(sha256.lowercased())\n\(size)".utf8)
    }

    static func isValid(_ offer: UpdateOffer, key: Curve25519.Signing.PublicKey) -> Bool {
        guard offer.signature.count == 64 else { return false }
        return key.isValidSignature(offer.signature, for: message(version: offer.version, sha256: offer.sha256, size: offer.size))
    }

    /// SHA-256 (lowercase hex) and size of a file, read in pieces.
    static func digest(of file: URL) throws -> (sha256: String, size: Int) {
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        var hasher = SHA256(), size = 0
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk); size += chunk.count
        }
        return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), size)
    }

    /// The downloaded file is the one the manifest describes, and the manifest's description is signed by our key.
    static func verify(file: URL, offer: UpdateOffer, key: Curve25519.Signing.PublicKey) throws {
        guard isValid(offer, key: key) else { throw UpdateError.badSignature }
        let d = try digest(of: file)
        guard d.size == offer.size else { throw d.size < offer.size ? UpdateError.incomplete : UpdateError.badSignature }
        guard d.sha256 == offer.sha256 else { throw UpdateError.badSignature }
    }
}
