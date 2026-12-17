// Creates the Ed25519 key that signs Mac updates (once). Usage:
//   swift scripts/update-keygen.swift [folder]        (default ~/.soundquar-signing)
// Writes <folder>/mac-ed25519.key (the SECRET key, mode 600, never share or commit it) and <folder>/mac-ed25519.pub,
// and prints only the public key (base64), which goes into Sources/SoundQuar/Update/UpdateConfig.swift.
// An existing key is never overwritten: losing it means no further update can be signed.
import CryptoKit
import Foundation

let fm = FileManager.default
let args = CommandLine.arguments
let dir = args.count > 1 ? args[1] : NSHomeDirectory() + "/.soundquar-signing"
let keyPath = dir + "/mac-ed25519.key", pubPath = dir + "/mac-ed25519.pub"

if fm.fileExists(atPath: keyPath) {
    FileHandle.standardError.write("A key already exists at \(keyPath); not overwritten.\n".data(using: .utf8)!)
    exit(1)
}
do {
    try fm.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir)
    let key = Curve25519.Signing.PrivateKey()
    let secret = key.rawRepresentation.base64EncodedString() + "\n"
    // created with mode 600 from the start, so the secret is never readable by others even for a moment
    guard fm.createFile(atPath: keyPath, contents: Data(secret.utf8), attributes: [.posixPermissions: 0o600]) else {
        throw NSError(domain: "keygen", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot write \(keyPath)"])
    }
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    try (pub + "\n").write(toFile: pubPath, atomically: true, encoding: .utf8)
    print(pub)
} catch {
    FileHandle.standardError.write("keygen failed: \(error.localizedDescription)\n".data(using: .utf8)!)
    exit(1)
}
