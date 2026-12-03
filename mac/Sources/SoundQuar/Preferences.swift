import Foundation

/// User settings, stored in UserDefaults.
enum Prefs {
    private static let d = UserDefaults.standard

    static var discordEnabled: Bool {
        get { d.object(forKey: "discordEnabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "discordEnabled") }
    }

    /// Discord Application ID (not a secret). Can also be given via CUMULUS_DISCORD_APP_ID.
    static var discordClientID: String {
        get {
            let v = d.string(forKey: "discordClientID") ?? ""
            return v.isEmpty ? (ProcessInfo.processInfo.environment["CUMULUS_DISCORD_APP_ID"] ?? "") : v
        }
        set { d.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "discordClientID") }
    }
}
