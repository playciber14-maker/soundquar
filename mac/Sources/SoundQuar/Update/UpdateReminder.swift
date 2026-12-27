import AppKit
import Foundation
import UserNotifications

/// "Позже" on the card about a new version: that version keeps quiet for a day (0.16.0).
struct UpdateLater: Codable, Equatable {
    static let pause: TimeInterval = 24 * 3600
    let version: String
    let until: Date

    init(_ v: AppVersion, now: Date) { version = v.description; until = now.addingTimeInterval(Self.pause) }

    /// How long this version still keeps quiet; nil: the card may be shown. A clock set back does not make the day longer.
    func left(for v: AppVersion, now: Date) -> TimeInterval? {
        let s = until.timeIntervalSince(now)
        return version == v.description && s > 0 && s <= Self.pause ? s : nil
    }

    var json: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    init?(json: String?) {
        guard let d = json?.data(using: .utf8), let me = try? JSONDecoder().decode(Self.self, from: d) else { return nil }
        self = me
    }
}

/// The system's notification about a new version, for a window nobody sees. macOS asks for the permission the first time one is needed;
/// after a refusal only the card in the window is left.
@MainActor
final class UpdateNotice: NSObject, UNUserNotificationCenterDelegate {
    static let id = "soundquar.update"
    /// A click on the notification.
    var opened: () -> Void = {}
    /// Asked again after macOS has its answer: the question may stay on the screen for long, and by then the window can be open.
    var needed: () -> Bool = { true }
    /// nil outside a real app (a bare binary has no notifications: asking for them would stop it).
    private let center: UNUserNotificationCenter?

    override init() {
        let real = !AppMode.preview && Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" && !CommandLine.arguments.contains("--selftest")
        center = real ? .current() : nil
        super.init()
        center?.delegate = self
    }

    static func text(_ o: UpdateOffer) -> (title: String, body: String) {
        ("SoundQuar \(o.version)", "Вышла новая версия. Нажми, чтобы посмотреть, что нового, и обновить.")
    }

    func post(_ o: UpdateOffer) {
        guard let center else { return }
        let t = Self.text(o)
        Task {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true, needed() else { return }
            let c = UNMutableNotificationContent()
            c.title = t.title; c.body = t.body; c.sound = .default
            try? await center.add(UNNotificationRequest(identifier: Self.id, content: c, trigger: nil))
        }
    }
    func withdraw() { center?.removeDeliveredNotifications(withIdentifiers: [Self.id]) }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { if response.actionIdentifier == UNNotificationDefaultActionIdentifier { opened() } }
    }
    /// It is only sent while the window is not seen, so it is shown even if the app itself is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}
