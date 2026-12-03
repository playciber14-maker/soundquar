import Foundation

/// User settings, stored in UserDefaults.
enum Prefs {
    private static let d = UserDefaults.standard

    /// Play with the app's own player (AVPlayer) instead of the site's player. Off unless the user turns it on.
    static var nativePlayback: Bool {
        get { d.bool(forKey: "nativePlayback") }
        set { d.set(newValue, forKey: "nativePlayback") }
    }

    /// After the last track of the list the app's own player goes on with related tracks (as the site does). On by default.
    static var continueAfterList: Bool {
        get { d.object(forKey: "continueAfterList") as? Bool ?? true }
        set { d.set(newValue, forKey: "continueAfterList") }
    }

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
