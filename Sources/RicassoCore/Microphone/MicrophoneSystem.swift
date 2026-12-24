import Foundation

public nonisolated struct Microphone: Identifiable, Hashable, Sendable {
    /// The device UID.
    public let id: String
    public var name: String
    public var kind: SoundDevice.Kind
    public var canMute: Bool

    public init(id: String, name: String, kind: SoundDevice.Kind, canMute: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.canMute = canMute
    }
}

/// An app that is recording right now, and the microphones it uses.
public nonisolated struct Listener: Hashable, Sendable {
    public var name: String
    public var microphoneIDs: Set<String>

    public init(name: String, microphoneIDs: Set<String>) {
        self.name = name
        self.microphoneIDs = microphoneIDs
    }
}

/// The last time the sound moved to another output. A headset takes the microphone along.
public nonisolated struct OutputSwitch: Equatable, Sendable {
    public var name: String
    public var date: Date

    public init(name: String, date: Date) {
        self.name = name
        self.date = date
    }
}

/// What the microphone keeper needs from macOS. The real one lives in RicassoSystem.
public protocol MicrophoneSystem: AnyObject {
    var microphones: [Microphone] { get }
    var currentID: String? { get }
    var listeners: [Listener] { get }
    /// The built-in microphone is switched off by the hardware while the lid is closed.
    var isLidClosed: Bool { get }
    var outputSwitch: OutputSwitch? { get }
    var onChange: () -> Void { get set }

    func select(_ id: String) throws
    func isMuted(_ id: String) -> Bool
    func setMuted(_ isMuted: Bool, _ id: String) throws
}
