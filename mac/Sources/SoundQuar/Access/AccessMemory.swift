import CFNetwork
import Foundation

/// What is kept between starts: the person's choice and the way that worked. The same rules as on Windows (memory.rs).
struct AccessMemory: Equatable {
    enum Mode: String, CaseIterable, Sendable {
        case auto, always, off
        var title: String {
            switch self {
            case .auto: return "Авто"
            case .always: return "Всегда"
            case .off: return "Выключен"
            }
        }
    }
    /// The network must open by itself at this many starts in a row before the help is dropped: people change networks.
    static let openStarts = 3

    var mode = Mode.auto
    /// Not nil: this network needed help, and this way worked.
    var way: Way?
    var opened = 0

    init(mode: Mode = .auto, way: Way? = nil, opened: Int = 0) { (self.mode, self.way, self.opened) = (mode, way, opened) }

    /// Anything unknown or broken is left out: the app then starts as if for the first time.
    init(text: String?) {
        for line in (text ?? "").split(separator: "\n") {
            let p = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 2 else { continue }
            switch p[0] {
            case "mode": mode = Mode(rawValue: p[1]) ?? mode
            case "way": way = Way(rawValue: p[1]).flatMap { $0 == .none ? nil : $0 }
            case "opened": opened = Int(p[1]).flatMap { (0...Self.openStarts).contains($0) ? $0 : nil } ?? 0
            default: break
            }
        }
    }
    var text: String { "mode=\(mode.rawValue)\nway=\(way?.rawValue ?? "")\nopened=\(opened)" }

    /// The way to start with; nil: no help, everything as without this part. In "auto" a system proxy is left alone.
    func startWith(systemProxy: Bool) -> Way? {
        switch mode {
        case .off: return nil
        case .always: return way ?? .both
        case .auto: return systemProxy ? nil : way
        }
    }

    mutating func learn(_ found: Found) {
        switch found {
        case .open where way != nil:
            opened += 1
            if opened >= Self.openStarts { way = nil; opened = 0 }
        case .closed(let w, _):
            opened = 0
            if let w { way = w }
        case .open, .offline: break
        }
    }

    /// Is a proxy set in macOS (for https, SOCKS or by a setup script)? The windows use it by themselves.
    static func systemProxy(_ settings: [String: Any]? = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]) -> Bool {
        ["HTTPSEnable", "SOCKSEnable", "ProxyAutoConfigEnable"].contains { (settings?[$0] as? NSNumber)?.boolValue == true }
    }
}
