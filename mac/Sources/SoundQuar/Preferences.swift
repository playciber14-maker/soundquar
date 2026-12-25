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

    /// The Discord status ("Listening to SoundQuar"). On by default.
    static var discordEnabled: Bool {
        get { DiscordConfig.enabled(d.object(forKey: "discordEnabled")) }
        set { d.set(newValue, forKey: "discordEnabled") }
    }

    /// Look for a new SoundQuar version at start and every 6 hours (Update/UpdateController). On by default.
    static var updateChecks: Bool {
        get { d.object(forKey: "updateChecks") as? Bool ?? true }
        set { d.set(newValue, forKey: "updateChecks") }
    }

    /// "Access to SoundCloud": the choice in Settings and what helped last time (Access/AccessMemory). nil: never started yet.
    static var access: String? {
        get { d.string(forKey: "siteAccess") }
        set { d.set(newValue, forKey: "siteAccess") }
    }

    /// Discord Application ID (not a secret): the built-in one (`DiscordConfig`), unless an older version saved the user's
    /// own one (no longer editable in the app) or CUMULUS_DISCORD_APP_ID gives one.
    static var discordClientID: String {
        DiscordConfig.resolve(stored: d.string(forKey: "discordClientID"),
                              env: ProcessInfo.processInfo.environment["CUMULUS_DISCORD_APP_ID"])
    }
}
