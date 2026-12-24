import Foundation

public nonisolated struct SoundDevice: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        case builtIn, headphones, display, usb, airPlay, virtual, other
    }

    /// The device UID. Unlike the numeric id, it survives reconnecting and restarting.
    public let id: String
    public var name: String
    public var kind: Kind

    public init(id: String, name: String, kind: Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

/// An app that plays sound, or did a moment ago. Helper processes are already folded into the app they belong to.
public nonisolated struct SoundingApp: Identifiable, Equatable, Sendable {
    /// The bundle identifier, or the path of the executable when there is none.
    public let id: String
    public var name: String
    public var isPlaying: Bool

    public init(id: String, name: String, isPlaying: Bool) {
        self.id = id
        self.name = name
        self.isPlaying = isPlaying
    }
}

/// macOS calls it "System Audio Recording": to change an app's volume, its sound has to pass through us.
public nonisolated enum CapturePermission: Sendable {
    case notAsked, granted, denied
}

/// What the mixer needs from macOS. The real one lives in RicassoSystem.
public protocol SoundSystem: AnyObject {
    var apps: [SoundingApp] { get }
    var outputs: [SoundDevice] { get }
    var currentOutputID: String? { get }
    /// `nil` when the volume is set on the device itself, as on many monitors.
    var outputVolume: Double? { get }
    var isOutputMuted: Bool { get }
    var capturePermission: CapturePermission { get }
    var onChange: () -> Void { get set }

    /// Reads everything anew, without waiting for macOS to announce a change.
    func look()
    /// After waking up: whatever was running before has to be started again.
    func restart()
    func selectOutput(_ id: String) throws
    func setOutputVolume(_ volume: Double) throws
    func setOutputMuted(_ isMuted: Bool) throws
    func requestCapturePermission() async -> CapturePermission
    /// How loud the app's own sound comes through. At 1 the app is let go and its sound no longer passes through us.
    func setGain(_ gain: Float, for appID: String) throws
    func releaseAll()
}
