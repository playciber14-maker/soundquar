import Foundation

/// User settings, stored in UserDefaults.
enum Prefs {
    private static let d = UserDefaults.standard

    /// After the last track of the list the app's own player goes on with related tracks (as the site does). On by default.
    static var continueAfterList: Bool {
        get { d.object(forKey: "continueAfterList") as? Bool ?? true }
        set { d.set(newValue, forKey: "continueAfterList") }
    }

    /// Smooth transition between tracks, in seconds (`Crossfade`): 0 = off, the default.
    static var crossfadeSeconds: Int {
        get { Crossfade.stored(d.object(forKey: "crossfadeSeconds")) }
        set { d.set(Crossfade.clamp(newValue), forKey: "crossfadeSeconds") }
    }

    /// The small player window stays over other apps' windows. On by default.
    static var miniOnTop: Bool {
        get { d.object(forKey: "miniOnTop") as? Bool ?? true }
        set { d.set(newValue, forKey: "miniOnTop") }
    }

    /// Control-Option-Command-M opens the small player window from any app. On by default.
    static var miniHotKey: Bool {
        get { d.object(forKey: "miniHotKey") as? Bool ?? true }
        set { d.set(newValue, forKey: "miniHotKey") }
    }

    /// Where the user left the small player window (nil: never moved).
    static var miniOrigin: CGPoint? {
        get { (d.array(forKey: "miniOrigin") as? [Double]).flatMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil } }
        set { d.set(newValue.map { [Double($0.x), Double($0.y)] }, forKey: "miniOrigin") }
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
