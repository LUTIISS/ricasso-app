import Foundation
import Observation

/// A volume of its own for every app, and one for the output.
@Observable
public final class Mixer {
    public struct Channel: Identifiable, Equatable {
        public let id: String
        public var name: String
        public var volume: Double
        public var isMuted: Bool
        public var isPlaying: Bool
    }

    public nonisolated struct Setting: Codable, Equatable, Sendable {
        public var volume: Double
        public var isMuted: Bool

        public init(volume: Double = 1, isMuted: Bool = false) {
            self.volume = volume
            self.isMuted = isMuted
        }

        static let untouched = Setting()
    }

    /// In the order the apps were first heard, so that faders do not jump from under the pointer.
    public private(set) var channels: [Channel] = []
    public private(set) var outputs: [SoundDevice] = []
    public private(set) var output: SoundDevice?
    /// `nil` when the volume can only be changed on the device itself.
    public private(set) var outputVolume: Double?
    public private(set) var isOutputMuted = false
    public private(set) var permission: CapturePermission = .notAsked
    /// The user moved a fader, but macOS has not allowed it yet.
    public private(set) var needsPermission = false
    /// The trouble with the output if there is one, otherwise the trouble with an app.
    public var problem: String? { outputProblem ?? appProblem }

    private var outputProblem: String?
    private var appProblem: String?

    @ObservationIgnored private let system: any SoundSystem
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let save: ([String: Setting]) -> Void
    @ObservationIgnored private var settings: [String: Setting]
    @ObservationIgnored private var lastHeard: [String: Date] = [:]

    /// An app that went quiet keeps its fader for a while, or a pause between two songs would take it away.
    static let quietTime: TimeInterval = 5 * 60

    public init(
        system: any SoundSystem, settings: [String: Setting] = [:],
        now: @escaping () -> Date = { .now }, save: @escaping ([String: Setting]) -> Void = { _ in }
    ) {
        self.system = system
        self.settings = settings
        self.now = now
        self.save = save
        system.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    // MARK: Reading the system

    /// When the panel is about to be shown.
    public func look() {
        system.look()
        refresh()
    }

    /// When the Mac wakes up.
    public func restart() {
        system.restart()
    }

    public func refresh() {
        let before = permission
        permission = system.capturePermission
        if permission == .granted {
            needsPermission = false
        } else if before == .granted {
            // Withdrawn while we were running: a tap without the permission delivers silence.
            system.releaseAll()
        }
        outputs = system.outputs
        output = outputs.first { $0.id == system.currentOutputID }
        outputVolume = system.outputVolume
        isOutputMuted = system.isOutputMuted

        let apps = system.apps
        let known = Dictionary(uniqueKeysWithValues: channels.enumerated().map { ($1.id, $0) })
        for app in apps where app.isPlaying { lastHeard[app.id] = now() }

        let updated = apps
            .filter { isWorthShowing($0) }
            .sorted { (known[$0.id] ?? .max, $0.name) < (known[$1.id] ?? .max, $1.name) }
            .map { app in
                // Without the permission every app plays by itself, whatever was set before. The faders say the same.
                let setting = permission == .granted ? settings[app.id] ?? .untouched : .untouched
                return Channel(id: app.id, name: app.name, volume: setting.volume, isMuted: setting.isMuted, isPlaying: app.isPlaying)
            }
        if updated != channels { channels = updated }
        applyAll()
    }

    private func isWorthShowing(_ app: SoundingApp) -> Bool {
        if app.isPlaying { return true }
        // A quiet app that was turned down stays in sight: otherwise nobody would remember why it is quiet.
        if permission == .granted, let setting = settings[app.id], setting != .untouched { return true }
        return lastHeard[app.id].map { now().timeIntervalSince($0) < Self.quietTime } ?? false
    }

    // MARK: Apps

    public func setVolume(_ volume: Double, for id: Channel.ID) {
        change(id) { setting in
            setting.volume = min(max(volume, 0), 1)
            // Moving the fader is asking to hear the app.
            setting.isMuted = false
        }
    }

    public func toggleMute(_ id: Channel.ID) {
        change(id) { $0.isMuted.toggle() }
    }

    private func change(_ id: Channel.ID, _ edit: (inout Setting) -> Void) {
        guard let index = channels.firstIndex(where: { $0.id == id }) else { return }
        guard permission == .granted else {
            needsPermission = true
            return
        }
        var setting = settings[id] ?? .untouched
        edit(&setting)
        channels[index].volume = setting.volume
        channels[index].isMuted = setting.isMuted
        settings[id] = setting == .untouched ? nil : setting
        save(settings)
        applyAll()
    }

    public func allowCapture() async {
        permission = await system.requestCapturePermission()
        needsPermission = permission == .denied
        refresh()
    }

    public func dismissPermission() {
        needsPermission = false
    }

    private func applyAll() {
        // Asked anew every time, so a trouble that is over does not stay on the panel.
        var trouble: String?
        if permission == .granted {
            for channel in channels {
                do {
                    try system.setGain(Self.gain(channel.isMuted ? 0 : channel.volume), for: channel.id)
                } catch {
                    trouble = trouble ?? "\(channel.name): \(error.localizedDescription)"
                }
            }
        }
        if appProblem != trouble { appProblem = trouble }
    }

    /// Ears hear ratios: a straight line would keep everything loud until the very bottom of the fader.
    /// Squared, half of the fader is about half as loud.
    public nonisolated static func gain(_ volume: Double) -> Float {
        Float(volume * volume)
    }

    // MARK: Output

    public func chooseOutput(_ id: SoundDevice.ID) {
        attempt { try system.selectOutput(id) }
    }

    public func setOutputVolume(_ volume: Double) {
        guard outputVolume != nil else { return }
        attempt {
            let volume = min(max(volume, 0), 1)
            try system.setOutputVolume(volume)
            outputVolume = volume
            if isOutputMuted { try system.setOutputMuted(false) }
        }
    }

    public func toggleOutputMute() {
        attempt { try system.setOutputMuted(!isOutputMuted) }
    }

    private func attempt(_ action: () throws -> Void) {
        outputProblem = nil
        do {
            try action()
        } catch {
            outputProblem = error.localizedDescription
        }
        refresh()
    }

    /// Before the app quits: every app gets its own full sound back.
    public func shutDown() {
        // Letting go is itself a change, and answering it would take the apps over again.
        system.onChange = {}
        system.releaseAll()
    }
}
