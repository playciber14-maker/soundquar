import Foundation

/// Which Discord application the status is shown under. The app's own one ("SoundQuar") is built in, so the status works
/// right after installing; an Application ID saved by an older version (or given via CUMULUS_DISCORD_APP_ID) still wins.
/// An Application ID is not a secret.
enum DiscordConfig {
    /// The SoundQuar application on the Discord developer portal. The only place this ID is written.
    static let defaultClientID = "1575491386831282238"

    /// A Discord Application ID is a number of 17 to 20 digits (older ones start at 15).
    static func isValid(_ id: String) -> Bool {
        let t = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return (15...22).contains(t.count) && t.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.decimalDigits.contains($0) }
    }

    /// The ID to use: a valid saved one, else a valid one from the environment, else the built-in one.
    static func resolve(stored: String?, env: String?) -> String {
        for v in [stored, env] {
            if let v, isValid(v) { return v.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return defaultClientID
    }

    /// The switch: on unless the user turned it off.
    static func enabled(_ raw: Any?) -> Bool { raw as? Bool ?? true }
}
