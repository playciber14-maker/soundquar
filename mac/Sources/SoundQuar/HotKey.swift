import Carbon.HIToolbox

/// One keyboard shortcut that works while another app is in front. macOS needs no permission for it (the app is told about
/// this one combination only, it does not read the keyboard).
@MainActor
final class HotKey {
    private var key: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) { self.action = action }

    var registered: Bool { key != nil }

    /// Control + Option + Command + M. False when macOS refuses it.
    @discardableResult
    func register() -> Bool {
        guard key == nil else { return true }
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let me = Unmanaged.passUnretained(self).toOpaque()         // lives as long as the app
            InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
                guard let me else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated { Unmanaged<HotKey>.fromOpaque(me).takeUnretainedValue().action() }
                return noErr
            }, 1, &kind, me, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x5351_4D50), id: 1)     // "SQMP"
        let code = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey | cmdKey), id,
                                       GetApplicationEventTarget(), 0, &key)
        if code != noErr { key = nil }
        return code == noErr
    }

    func unregister() {
        if let key { UnregisterEventHotKey(key) }
        key = nil
    }
}
