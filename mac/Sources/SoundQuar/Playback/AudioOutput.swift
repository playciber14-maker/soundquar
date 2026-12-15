import CoreAudio
import Foundation

/// The Mac's default sound output (CoreAudio): whether there is one, and a call when it changes.
enum AudioOutput {
    private static var defaultOutput: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    /// True when macOS has a default output device (speakers, headphones, a display with sound...).
    static func hasDevice() -> Bool {
        var address = defaultOutput
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != AudioDeviceID(kAudioObjectUnknown)
    }

    /// Calls `handler` on the main queue whenever the default output device changes. Kept for the app's lifetime.
    static func watch(_ handler: @escaping @MainActor () -> Void) {
        var address = defaultOutput
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main) { _, _ in
            MainActor.assumeIsolated { handler() }
        }
    }
}
