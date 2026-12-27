import Foundation
import WebKit

/// "Access to SoundCloud" (0.13.0): decides whether the go-between is used and tells the site's window, the covers, the sound and
/// Settings. Unlike on Windows, everything is switched while the app runs, without a restart:
/// - on an open network the go-between is not even started, and one quiet look in the background confirms that nothing is needed;
/// - when SoundCloud turns out to be closed, the way that helps is turned on at once and remembered for the next start.
/// The last look is written to Application Support/SoundQuar/Logs/access.txt (host names of SoundCloud and results; no
/// addresses, no pages, no keys).
@MainActor
final class SiteAccess: ObservableObject {
    typealias Mode = AccessMemory.Mode
    /// spare: opens by itself, the help is on just in case; nothing: no way helped; proxy: macOS has its own, "auto" leaves it alone.
    enum State: String, CaseIterable { case off, checking, open, spare, helped, nothing, proxy, offline, failed }
    struct Report: Equatable {
        var mode = Mode.auto
        var state = State.checking
        /// the covers open too
        var covers = true
    }

    @Published private(set) var report = Report()
    /// The go-between is in use now.
    private(set) var active = false
    /// How many connections go through it now.
    var connections: Int { goBetween?.connections ?? 0 }

    /// The go-between's port, or nil: as any program. Called at every change.
    var onSwitch: (UInt16?) -> Void = { _ in }
    /// SoundCloud can be reached now (by itself or with help): a page that did not open can be loaded again.
    var onReachable: () -> Void = {}
    var notice: (String, Double) -> Void = { _, _ in }

    /// Without internet the look is repeated, for ten minutes.
    private let again: TimeInterval, times: Int
    private let makeDoors: () -> Doors
    private lazy var doors = makeDoors()
    private let save: (String) -> Void
    private let systemProxy: () -> Bool
    private let logFile: URL?
    private let lookAt: @Sendable (Doors, AccessProbe.Notes, @escaping @Sendable (Way) -> Void) -> Found
    private(set) var memory: AccessMemory
    private var goBetween: GoBetween?
    /// Every look has a number; the answer of one that is no longer wanted is dropped.
    private var look = 0

    init(doors: @escaping () -> Doors = Doors.real, load: () -> String? = { Prefs.access }, save: @escaping (String) -> Void = { Prefs.access = $0 },
         systemProxy: @escaping () -> Bool = { AccessMemory.systemProxy() }, logFile: URL? = SiteAccess.log, again: TimeInterval = 20, times: Int = 30,
         lookAt: @escaping @Sendable (Doors, AccessProbe.Notes, @escaping @Sendable (Way) -> Void) -> Found = { AccessProbe.look($0, $1, early: $2) }) {
        makeDoors = doors
        self.lookAt = lookAt
        (self.save, self.systemProxy, self.logFile, self.again, self.times) = (save, systemProxy, logFile, again, times)
        memory = AccessMemory(text: load())
        report.mode = memory.mode
    }

    nonisolated static var log: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SoundQuar/Logs/access.txt")
    }

    /// Before the site is loaded.
    func start() { settle() }

    /// The choice in Settings. Works at once; a track that plays now goes on as it is.
    func setMode(_ m: Mode) {
        guard m != memory.mode || report.state == .failed else { return }
        memory.mode = m
        save(memory.text)
        report.mode = m
        let before = active
        settle()
        if active, !before { onReachable() }
    }

    /// Turns the help on or off as the choice and the memory say, then looks how SoundCloud opens.
    private func settle() {
        look += 1
        Net.looking(false)
        let proxy = systemProxy()
        if let way = memory.startWith(systemProxy: proxy) {
            guard turnOn(way) else { set(.failed); return }
        } else if active { turnOff() }
        if memory.mode == .off { set(.off); return }
        if memory.mode == .auto, proxy { set(.proxy); return }
        set(.checking)
        startLook(look, turn: 1)
    }

    private func set(_ s: State, covers: Bool = true) {
        let r = Report(mode: memory.mode, state: s, covers: covers)
        if r != report { report = r }
    }

    @discardableResult private func turnOn(_ way: Way) -> Bool {
        if goBetween == nil { goBetween = GoBetween(doors, way: way); goBetween?.warmUp() }
        guard let goBetween else { return false }
        goBetween.way = way
        if !active { active = true; onSwitch(goBetween.port) }
        return true
    }
    /// The go-between itself stays for the connections that are open: a track that plays is not cut off.
    private func turnOff() { active = false; onSwitch(nil) }

    private func startLook(_ id: Int, turn: Int) {
        Net.looking(true)
        let doors = self.doors, lookAt = self.lookAt, notes = AccessProbe.Notes()
        inBackground("access-look") { [weak self] in
            let found = lookAt(doors, notes) { way in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.helps(way, id) } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.seen(found, notes, id, turn) } }
        }
    }

    /// The way that helps is known: it is not worth waiting for the rest of the look.
    private func helps(_ way: Way, _ id: Int) {
        guard id == look else { return }
        let new = !active, better = goBetween?.way != way
        guard turnOn(way), new || better else { return }
        onReachable()
        if new { notice("SoundQuar нашёл доступ к SoundCloud.", 6) }
    }

    private func seen(_ found: Found, _ notes: AccessProbe.Notes, _ id: Int, _ turn: Int) {
        guard id == look else { return }
        memory.learn(found)
        save(memory.text)
        writeLog(found, notes)
        Net.looking(false)
        var covers = true
        if case .closed(_, false) = found { covers = false }
        let before = report.state
        set(Self.state(found, active: active), covers: covers)
        if report.state == .open || report.state == .spare { onReachable() }
        if report.state == .nothing, before != .nothing { notice("SoundCloud не открывается в этой сети. Подробнее: Настройки, «Доступ к SoundCloud».", 12) }
        if found == .offline, turn < times {
            DispatchQueue.main.asyncAfter(deadline: .now() + again) { [weak self] in
                MainActor.assumeIsolated { if let self, id == self.look { self.startLook(id, turn: turn + 1) } }
            }
        }
    }

    static func state(_ found: Found, active: Bool) -> State {
        switch found {
        case .offline: return .offline
        case .open: return active ? .spare : .open
        case .closed(let way, _): return way == nil || !active ? .nothing : .helped
        }
    }

    /// Only the last look is kept.
    private func writeLog(_ found: Found, _ notes: AccessProbe.Notes) {
        guard let logFile else { return }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let result: String
        switch found {
        case .open: result = "open"
        case .offline: result = "no internet"
        case .closed(let way, let covers): result = "closed, helps: \(way?.rawValue ?? "nothing"), covers: \(covers)"
        }
        let text = "SoundQuar \(version) access, \(ISO8601DateFormatter().string(from: Date()))\nmode \(memory.mode.rawValue), way in use "
            + "\(active ? goBetween?.way.rawValue ?? "off" : "off"), system proxy \(systemProxy())\nresult: \(result)\n" + notes.lines.joined(separator: "\n") + "\n"
        try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: logFile, atomically: true, encoding: .utf8)
    }

    /// For the page pictures: an invented state.
    func showPreview(_ r: Report) { report = r }

    /// The switch the app uses: the site's window (and the sign-in windows, which share its store), the covers, the sound and
    /// SoundCloud's embedded player.
    static func switchApp(_ port: UInt16?) {
        WKWebsiteDataStore.default().proxyConfigurations = port.map { [Fetch.proxy($0)] } ?? []
        Net.use(port: port)
        WidgetPage.use(port: port)
    }
}

/// What Settings say.
extension SiteAccess.Report {
    static let about = "Если SoundCloud в твоей сети не открывается, SoundQuar сам найдёт к нему доступ. Касается только SoundCloud, пароль и данные аккаунта эта функция не видит."

    var text: String {
        switch state {
        case .off: return "SoundQuar соединяется с SoundCloud как обычная программа."
        case .checking: return "Проверяю, открывается ли SoundCloud в этой сети…"
        case .open: return "В этой сети SoundCloud открывается сам."
        case .spare: return "SoundCloud сейчас открывается и сам. Доступ через SoundQuar включён на всякий случай."
        case .helped: return "Сам SoundCloud в этой сети не открывается. Доступ через SoundQuar включён и работает." + (covers ? "" : " Обложки могут не загрузиться.")
        case .nothing: return "SoundCloud не открывается в этой сети, и SoundQuar не смог это исправить."
        case .proxy: return "В macOS включён прокси, поэтому «Авто» ничего не меняет."
        case .offline: return "Нет связи с интернетом. Скоро проверю ещё раз."
        case .failed: return "Доступ не включился. Перезапусти SoundQuar."
        }
    }
}
