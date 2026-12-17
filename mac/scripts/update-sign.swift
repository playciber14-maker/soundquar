// Signs a Mac update file (or checks a signature). The signed text must match UpdateSignature.message in the app:
//   "SoundQuar update v1\ndarwin-aarch64\n<version>\n<sha256>\n<size>"
// Usage:
//   swift scripts/update-sign.swift sign <zip> <version> [secret-key-file]   (default ~/.soundquar-signing/mac-ed25519.key)
//       prints {"sha256": ..., "size": ..., "signature": ...}; the secret key itself is never printed
//   swift scripts/update-sign.swift verify <zip> <version> <signature-base64> <public-key-base64>
//       exit 0 if valid
import CryptoKit
import Foundation

func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

func version(_ s: String) -> String {
    let p = s.split(separator: ".", omittingEmptySubsequences: false)
    guard p.count == 3, p.allSatisfy({ !$0.isEmpty && $0.count <= 6 && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { fail("bad version \(s): X.Y.Z only") }
    return p.map { String(Int($0)!) }.joined(separator: ".")
}

func digest(_ path: String) -> (String, Int) {
    guard let h = FileHandle(forReadingAtPath: path) else { fail("cannot read \(path)") }
    var hasher = SHA256(), size = 0
    while true {
        let chunk = h.readData(ofLength: 1 << 20)
        if chunk.isEmpty { break }
        hasher.update(data: chunk); size += chunk.count
    }
    return (hasher.finalize().map { String(format: "%02x", $0) }.joined(), size)
}

func message(_ v: String, _ sha: String, _ size: Int) -> Data { Data("SoundQuar update v1\ndarwin-aarch64\n\(v)\n\(sha)\n\(size)".utf8) }

let a = CommandLine.arguments
guard a.count >= 4 else { fail("usage: sign <zip> <version> [key] | verify <zip> <version> <sig> <pub>") }
let v = version(a[3])
let (sha, size) = digest(a[2])
switch a[1] {
case "sign":
    let keyPath = a.count > 4 ? a[4] : NSHomeDirectory() + "/.soundquar-signing/mac-ed25519.key"
    guard let text = try? String(contentsOfFile: keyPath, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else { fail("cannot read the secret key at \(keyPath)") }
    guard let sig = try? key.signature(for: message(v, sha, size)) else { fail("signing failed") }
    let out: [String: Any] = ["version": v, "sha256": sha, "size": size, "signature": sig.base64EncodedString(),
                              "publicKey": key.publicKey.rawRepresentation.base64EncodedString()]
    let d = try! JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
    print(String(decoding: d, as: UTF8.self))
case "verify":
    guard a.count >= 6, let sig = Data(base64Encoded: a[4]), let raw = Data(base64Encoded: a[5]),
          let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { fail("bad signature or public key") }
    if pub.isValidSignature(sig, for: message(v, sha, size)) { print("signature OK (\(v), \(size) bytes)") } else { fail("signature INVALID") }
default:
    fail("unknown command \(a[1])")
}
