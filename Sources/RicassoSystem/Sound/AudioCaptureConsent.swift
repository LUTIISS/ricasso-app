import Foundation
import RicassoCore

/// The "System Audio Recording" permission.
///
/// There is no public way to ask whether it was given: a tap without it simply delivers silence, and the app would go
/// mute for no visible reason. So the question goes to the system framework directly. If it ever disappears, the mixer
/// falls back to trying.
enum AudioCaptureConsent {
    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let framework = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @Sendable @convention(block) (Bool) -> Void) -> Void

    private static func function<Function>(_ name: String, as type: Function.Type) -> Function? {
        guard let framework, let symbol = dlsym(framework, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    static var state: CapturePermission {
        guard let preflight = function("TCCAccessPreflight", as: Preflight.self) else { return .granted }
        return switch preflight(service, nil) {
        case 0: .granted
        case 1: .denied
        default: .notAsked
        }
    }

    static func request() async -> CapturePermission {
        guard state == .notAsked, let request = function("TCCAccessRequest", as: Request.self) else { return state }
        return await withCheckedContinuation { continuation in
            request(service, nil) { isGranted in continuation.resume(returning: isGranted ? .granted : .denied) }
        }
    }
}

/// For the list of permissions in settings.
public enum AudioCapture {
    public static var isAllowed: Bool { AudioCaptureConsent.state == .granted }
}
