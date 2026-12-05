#if canImport(AVFoundation) && os(iOS)
import AVFoundation

/// The microphone permission. Add `NSMicrophoneUsageDescription` to Info.plist
/// first, or iOS terminates the app when it asks.
public enum VoiceMintPermissions {
    public enum Microphone {
        case granted, denied, undetermined
    }

    public static var microphone: Microphone {
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    /// Shows the system prompt the first time; afterwards answers at once
    /// (send the user to Settings when it is `false`).
    public static func requestMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
    }
}
#endif
