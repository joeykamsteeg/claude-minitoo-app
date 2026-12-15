import AppKit
import CoreAudio

/// Plays the session sounds on the MiniToo's speaker, which macOS knows as a Bluetooth audio output.
/// Your default output stays as it is. Without the MiniToo as an output, the sound plays on the Mac.
enum SoundPlayer {
    /// Plays the cue at `volume` (0 to 1, on top of the output's own volume).
    /// Returns how long the sound lasts, or nil when it didn't play.
    @discardableResult
    static func play(_ cue: SoundCue, volume: Double = 1) -> TimeInterval? {
        guard let sound = NSSound(named: cue.soundName)?.copy() as? NSSound else {
            log("Missing system sound \(cue.soundName)")
            return nil
        }
        sound.volume = Float(min(max(volume, 0), 1))
        if let device = outputDeviceUID(nameContaining: "minitoo") {
            sound.playbackDeviceIdentifier = device
        }
        guard sound.play() else {
            log("Could not play the \(cue.soundName) sound")
            return nil
        }
        return sound.duration
    }

    /// The UID of the first audio output whose name contains `fragment`.
    static func outputDeviceUID(nameContaining fragment: String) -> String? {
        devices().first { device in
            hasOutput(device) && (string(of: device, kAudioObjectPropertyName)?.localizedCaseInsensitiveContains(fragment) ?? false)
        }.flatMap { string(of: $0, kAudioDevicePropertyDeviceUID) }
    }

    private static func devices() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func hasOutput(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func string(of device: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
