import Cocoa
import CoreAudio
import IOKit.hidsystem

/// Pauses music or video while dictating. macOS has no public way to pause
/// another app, so this presses the play/pause media key, and only when a
/// known player is audibly playing. Otherwise the key would start playback.
enum Media {
    static let players = [
        "com.apple.Music", "com.apple.TV", "com.apple.podcasts", "com.apple.QuickTimePlayerX", "com.apple.Safari", "com.apple.WebKit",
        "com.spotify.client", "com.tidal.desktop", "org.videolan.vlc", "com.colliderli.iina",
        "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser",
    ]

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, into value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) } == noErr
    }

    /// Bundle identifiers of all processes that are sending audio to an output.
    static func audible() -> [String] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
        return processes.compactMap { process in
            var running = UInt32(0)
            var bundle: Unmanaged<CFString>?
            guard read(process, kAudioProcessPropertyIsRunningOutput, into: &running), running != 0,
                  read(process, kAudioProcessPropertyBundleID, into: &bundle) else { return nil }
            return bundle?.takeRetainedValue() as String?
        }
    }

    static func playing() -> Bool {
        audible().contains { bundle in players.contains { bundle.hasPrefix($0) } }
    }

    /// Pauses playback and reports whether there was any.
    static func pause() -> Bool {
        guard playing() else { return false }
        toggle()
        return true
    }

    /// Presses the play/pause media key.
    static func toggle() {
        for state in [0xa, 0xb] { // key down, key up
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)), timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8, data1: Int(NX_KEYTYPE_PLAY) << 16 | state << 8, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
