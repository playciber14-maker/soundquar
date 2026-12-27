import Combine
import Foundation

/// The equalizer of the app: its settings, what the audio threads get of them, and what the panel shows. One for the whole app
/// (`NowPlayingBridge.equalizer`). A change is heard at once; it is written to the disk when the hand lets go.
@MainActor
final class EqualizerModel: ObservableObject {
    @Published private(set) var settings: EqualizerSettings
    /// How much quieter everything plays now, in dB (0 while it is off).
    @Published private(set) var quieter = 0.0
    /// The playing track came in a way the equalizer cannot touch.
    @Published var beyond = false
    /// Told when it is turned on: the playing track has to be opened anew, through the filters.
    var turnedOn: (() -> Void)?
    let sound = EqualizerSound()
    private let save: (String) -> Void
    private var saved: String

    init(load: () -> String?, save: @escaping (String) -> Void) {
        settings = EqualizerSettings(json: load())
        self.save = save
        saved = ""
        saved = settings.json
        push()
    }
    /// The app's own: kept in the settings of this Mac. The checks and the previews neither read nor change them.
    static func ofApp() -> EqualizerModel {
        let trial = AppMode.preview || CommandLine.arguments.contains("--selftest")
        return EqualizerModel(load: { trial ? nil : Prefs.equalizer }, save: { if !trial { Prefs.equalizer = $0 } })
    }

    /// `done` is false while a slider is being dragged (nothing is written then).
    func change(done: Bool = true, _ what: (inout EqualizerSettings) -> Void) {
        var s = settings
        what(&s)
        let was = settings.on
        if s != settings { settings = s; push() }
        if done { let j = s.json; if j != saved { saved = j; save(j) } }
        if s.on, !was { turnedOn?() }
    }
    private func push() {
        let q = sound.set(settings.on ? settings.gains : nil)
        if q != quieter { quieter = q }
    }

    /// "Громкость снижена на 5 дБ, чтобы не хрипело." nil: nothing to say.
    static func note(quieter q: Double) -> String? {
        q < 0.5 ? nil : "Громкость снижена на \(Int(q.rounded())) дБ, чтобы не хрипело."
    }
}
