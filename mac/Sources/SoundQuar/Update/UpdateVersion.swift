import Foundation

/// An app version of exactly three numbers, "X.Y.Z" (an optional leading "v" is allowed), compared number by number:
/// 0.8.1 < 0.8.10 < 0.9.0. Anything else (pre-releases such as "0.9.1-beta", build suffixes, four parts, letters,
/// spaces inside, huge numbers) is not a version: such an offer is never installed.
struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    let major: Int, minor: Int, patch: Int

    init?(_ text: String) {
        var s = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if s.first == "v" { s = s.dropFirst() }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var n: [Int] = []
        for p in parts {
            // only ASCII digits, at most 6 of them (no "+1", no "١", no overflow)
            guard !p.isEmpty, p.count <= 6, p.allSatisfy({ $0.isASCII && $0.isNumber }), let v = Int(p) else { return nil }
            n.append(v)
        }
        major = n[0]; minor = n[1]; patch = n[2]
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (a: AppVersion, b: AppVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    /// The running app's version (Info.plist). nil outside a built .app (`swift run`): then updates are off.
    static var current: AppVersion? {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).flatMap(AppVersion.init)
    }
}

/// When to show the button and when to look for a new version.
enum UpdateDecision {
    /// Every 6 hours after the first check, which comes a little after launch.
    static let interval: TimeInterval = 6 * 3600
    static let firstDelay: TimeInterval = 10

    /// The button appears only for a version strictly newer than the running one (an equal or older one is ignored).
    static func shouldShow(current: AppVersion?, offered: AppVersion) -> Bool {
        guard let current else { return false }
        return offered > current
    }

    /// An automatic check runs only when the setting is on and the last one was long enough ago.
    /// (The "Check now" button does not ask this: the user asked for it.)
    static func shouldAutoCheck(enabled: Bool, last: Date?, now: Date) -> Bool {
        guard enabled else { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval - 60 || now < last      // a clock set back also checks
    }
}
