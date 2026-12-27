import AppKit
import Combine
import CryptoKit
import Foundation

/// Looks for a new version at start and every 6 hours (when the setting is on), shows it, and installs it when asked.
@MainActor
final class UpdateController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case downloading(Double)
        case verifying
        case installing
        case failed(String)
    }

    /// A newer version offered by the latest release (nil: nothing to show).
    @Published private(set) var offer: UpdateOffer? { didSet { remind() } }
    /// The card about it is on the screen: until it is installed or put off for a day.
    @Published private(set) var card = false
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var checking = false
    /// The answer to "Check now" (Settings); automatic checks say nothing.
    @Published private(set) var manualResult: String?

    let current: AppVersion?
    /// Whether music plays (a short warning before installing) and how to stop it.
    var isPlaying: () -> Bool = { false }
    var stopPlayback: () -> Void = {}

    /// Whether the window can be seen now. If not, the system tells about a new version, once for each.
    var isSeen: () -> Bool = { true }
    var tell: (UpdateOffer) -> Void = { _ in }
    var untell: () -> Void = {}
    var clock: () -> Date = { Date() }
    var loadLater: () -> String? = { Prefs.updateLater }
    var saveLater: (String?) -> Void = { Prefs.updateLater = $0 }
    var loadTold: () -> String? = { Prefs.updateTold }
    var saveTold: (String?) -> Void = { Prefs.updateTold = $0 }
    private var wake: Task<Void, Never>?

    private let fetch: () async throws -> Data
    private let key: Curve25519.Signing.PublicKey?
    private var loop: Task<Void, Never>?
    private(set) var lastCheck: Date?
    /// How many times the manifest was asked for (the self-test counts them).
    private(set) var fetches = 0

    init(current: AppVersion? = AppVersion.current, key: Curve25519.Signing.PublicKey? = UpdateConfig.effectivePublicKey,
         fetch: @escaping () async throws -> Data = { try await UpdateInstaller.fetchManifest(UpdateConfig.effectiveManifestURL) }) {
        self.current = current; self.key = key; self.fetch = fetch
    }

    /// The "Check for updates" setting (the self-test gives its own, so the Mac's settings are never touched).
    var isEnabled: () -> Bool = { Prefs.updateChecks }
    var saveEnabled: (Bool) -> Void = { Prefs.updateChecks = $0 }
    var enabled: Bool { isEnabled() }
    var busy: Bool {
        switch phase { case .downloading, .verifying, .installing: return true; default: return false }
    }

    // MARK: Schedule

    /// The first check a little after launch, then every 6 hours. A sleeping task, nothing runs in between.
    func start() {
        loop?.cancel()
        guard current != nil, !AppMode.preview else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(UpdateDecision.firstDelay))
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .seconds(UpdateDecision.interval))
            }
        }
    }

    func stop() { loop?.cancel(); loop = nil }

    /// One automatic step: checks only if the setting is on and it is time.
    func tick(now: Date = Date()) async {
        guard UpdateDecision.shouldAutoCheck(enabled: enabled, last: lastCheck, now: now) else { return }
        await check(manual: false)
    }

    func setEnabled(_ on: Bool) {
        saveEnabled(on)
        if !on && !busy { offer = nil; if case .failed = phase { phase = .idle } }
        if on { lastCheck = nil; start() }
    }

    // MARK: Check

    static let noUpdatesText = "Обновлений пока нет."

    func check(manual: Bool) async {
        guard !checking, !busy else { return }
        guard let current else { if manual { manualResult = "Версия приложения неизвестна: проверка работает только в собранном SoundQuar.app." }; return }
        checking = true
        if manual { manualResult = nil }
        defer { checking = false }
        lastCheck = Date()
        fetches += 1
        do {
            let data = try await fetch()
            let o = try UpdateManifest.parse(data)
            if UpdateDecision.shouldShow(current: current, offered: o.version) {
                if o != offer { offer = o; if case .failed = phase { phase = .idle } } else { remind() }
                if manual { manualResult = "Доступно обновление \(o.version)." }
            } else {
                if !busy { offer = nil }
                if manual { manualResult = "Установлена последняя версия." }
            }
        } catch UpdateManifestError.noPlatform {
            if manual { manualResult = "Установлена последняя версия." }      // the latest release has nothing for the Mac
        } catch UpdateError.httpStatus(404) {
            // the latest release has no latest.json (releases before 0.9.0, or one published without it): nothing to offer
            if manual { manualResult = Self.noUpdatesText }
        } catch {
            // automatic checks stay silent (no network, GitHub down): the next one comes in 6 hours
            if manual { manualResult = (error as? UpdateError)?.errorDescription ?? "Не удалось проверить: описание обновления на GitHub не читается." }
        }
    }

    // MARK: The card and the notification

    private func remind() {
        wake?.cancel(); wake = nil
        guard let offer else { if card { card = false }; untell(); return }
        let now = clock()
        if let left = AppMode.preview ? nil : UpdateLater(json: loadLater())?.left(for: offer.version, now: now) {
            card = false
            wake = Task { [weak self] in
                try? await Task.sleep(for: .seconds(left + 1))
                if !Task.isCancelled { self?.remind() }
            }
            return
        }
        if !card { card = true }
        if !AppMode.preview, !isSeen(), loadTold() != offer.version.description {
            saveTold(offer.version.description)
            tell(offer)
        }
    }

    /// "Позже": the card is back in a day, or at once with a newer version. The button in the top bar stays.
    func later() {
        guard let offer, !busy else { return }
        if case .failed = phase { phase = .idle }
        saveLater(UpdateLater(offer.version, now: clock()).json)
        untell()
        remind()
    }
    /// The notification was clicked: the card, even if it was put off.
    func showCard() {
        saveLater(nil)
        remind()
    }

    // MARK: Install

    /// Downloads, checks the signature and swaps the app, then restarts it. Only when the user pressed the button.
    func install() {
        guard let offer, let current, !busy else { return }
        guard let key else { phase = .failed(UpdateError.noKey.errorDescription!); return }
        let target = Bundle.main.bundleURL
        let place = InstallPlace.check(target)
        guard place == .ok else { phase = .failed(place.message); return }
        let installer = UpdateInstaller(key: key, bundleID: Bundle.main.bundleIdentifier ?? "", current: current)
        phase = .downloading(0)
        Task { [weak self] in
            var work: URL?
            do {
                let folder = try UpdateInstaller.makeWorkFolder(); work = folder
                let zip = try await installer.download(offer, into: folder) { p in
                    Task { @MainActor in if case .downloading = self?.phase { self?.phase = .downloading(p) } }
                }
                self?.phase = .verifying
                let app = try await Task.detached { try installer.prepare(zip: zip, offer: offer, in: folder) }.value
                self?.phase = .installing
                self?.stopPlayback()
                try UpdateInstaller.replace(target: target, with: app)
                try? FileManager.default.removeItem(at: folder)
                UpdateInstaller.relaunch(app: target, pid: ProcessInfo.processInfo.processIdentifier)
                NSApp.terminate(nil)
            } catch {
                if let work { try? FileManager.default.removeItem(at: work) }
                self?.phase = .failed((error as? UpdateError)?.errorDescription ?? "Не удалось установить обновление: \(error.localizedDescription)")
            }
        }
    }

    /// The preview renderer shows the button with a made-up offer.
    func showPreview(_ o: UpdateOffer, phase: Phase = .idle) { offer = o; self.phase = phase }
}
