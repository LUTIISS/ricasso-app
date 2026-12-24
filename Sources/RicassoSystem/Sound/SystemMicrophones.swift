import CoreAudio
import Foundation
import RicassoCore

/// Input devices, who listens to them, and their mute switches.
public final class SystemMicrophones: MicrophoneSystem {
    public var onChange: () -> Void = {}
    public private(set) var outputSwitch: OutputSwitch?

    private let lid: () -> Bool
    private let defaults: UserDefaults
    private var systemListeners: [AudioListener] = []
    private var deviceListeners: [AudioObject: [AudioListener]] = [:]
    private var processListeners: [AudioObject: [AudioListener]] = [:]
    private var identities: [AudioObject: AppIdentity?] = [:]
    /// What does not change while a device is connected. Every question to Core Audio is a trip to another process, and
    /// the sound system stirs every few seconds.
    private var devices: [AudioObject: Microphone] = [:]
    private var lastOutput: String?
    /// When a headset takes over, the output and the microphone move a few hundredths of a second apart, in any order.
    /// Both have to be in before the keeper judges who moved them.
    private lazy var changed = Coalescer(delay: .milliseconds(150)) { [weak self] in self?.update() }

    /// Microphones without a switch are turned down to zero instead. This is where they stood before.
    private var volumesBeforeMute: [String: Float] {
        get { defaults.dictionary(forKey: Self.volumesKey) as? [String: Float] ?? [:] }
        set { defaults.set(newValue, forKey: Self.volumesKey) }
    }

    static let volumesKey = "microphoneVolumesBeforeMute"

    public init(defaults: UserDefaults = .standard, isLidClosed: @escaping () -> Bool = { false }) {
        self.defaults = defaults
        lid = isLidClosed
        lastOutput = Self.outputName
        listen()
        watch()
    }

    private func listen() {
        let system = AudioObject.system
        systemListeners = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyProcessObjectList].map { selector in
            AudioListener(system, selector) { [weak self] in self?.changed.signal() }
        }
        systemListeners.append(AudioListener(system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            guard let self else { return }
            let name = Self.outputName
            if let name, name != lastOutput { outputSwitch = OutputSwitch(name: name, date: .now) }
            lastOutput = name
            changed.signal()
        })
        systemListeners.append(AudioListener(system, kAudioHardwarePropertyServiceRestarted) { [weak self] in self?.restart() })
    }

    /// After the sound server was restarted: it has forgotten who was listening.
    public func restart() {
        devices = [:]
        deviceListeners = [:]
        processListeners = [:]
        identities = [:]
        listen()
        update()
    }

    private static var outputName: String? {
        let id = AudioObject.system.value(kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(kAudioObjectUnknown))
        return id == kAudioObjectUnknown ? nil : AudioObject(id: id).string(kAudioObjectPropertyName)
    }

    private func update() {
        watch()
        onChange()
    }

    private func watch() {
        let present = AudioObject.system.objects(kAudioHardwarePropertyDevices)
        devices = devices.filter { present.contains($0.key) }
        for device in present where devices[device] == nil && device.isUsable(for: kAudioObjectPropertyScopeInput) {
            devices[device] = device.soundDevice.map {
                Microphone(id: $0.id, name: $0.name, kind: $0.kind, canMute: !Self.switches(device).isEmpty || !Self.volumes(device).isEmpty)
            }
        }
        deviceListeners = deviceListeners.filter { devices[$0.key] != nil }
        for device in devices.keys where deviceListeners[device] == nil {
            deviceListeners[device] = [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar].map { selector in
                AudioListener(device, selector, kAudioObjectPropertyScopeInput) { [weak self] in self?.changed.signal() }
            }
        }
        let processes = Set(AudioObject.system.objects(kAudioHardwarePropertyProcessObjectList))
        identities = identities.filter { processes.contains($0.key) }
        processListeners = processListeners.filter { processes.contains($0.key) }
        for process in processes where identities[process] == nil {
            identities[process] = .some(AppIdentity.of(process: process.value(kAudioProcessPropertyPID, default: pid_t(-1)), includingCalls: true))
        }
        // Half of the processes belong to the system or to another account. They are nobody we would name.
        for process in processes where processListeners[process] == nil && (identities[process] ?? nil) != nil {
            // "Is running input" can be read but never announces a change. These two do.
            processListeners[process] = [
                AudioListener(process, kAudioProcessPropertyIsRunning) { [weak self] in self?.changed.signal() },
                AudioListener(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput) { [weak self] in self?.changed.signal() },
            ]
        }
    }

    public var microphones: [Microphone] {
        devices.sorted { $0.key.id < $1.key.id }.map(\.value)
    }

    private func device(_ id: String) -> AudioObject? { devices.first { $0.value.id == id }?.key }

    public var currentID: String? {
        let id = AudioObject.system.value(kAudioHardwarePropertyDefaultInputDevice, default: AudioObjectID(kAudioObjectUnknown))
        return id == kAudioObjectUnknown ? nil : AudioObject(id: id).string(kAudioDevicePropertyDeviceUID)
    }

    public var isLidClosed: Bool { lid() }

    public var listeners: [Listener] {
        var found: [String: Set<String>] = [:]
        for (process, identity) in identities {
            guard let identity, process.value(kAudioProcessPropertyIsRunningInput, default: UInt32(0)) != 0 else { continue }
            let microphones = process.objects(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput).compactMap { devices[$0]?.id }
            // A volume mixer reads the sound of apps, not a microphone.
            if !microphones.isEmpty { found[identity.name, default: []].formUnion(microphones) }
        }
        return found.map { Listener(name: $0.key, microphoneIDs: $0.value) }.sorted { $0.name < $1.name }
    }

    // MARK: Changing

    public func select(_ id: String) throws {
        guard let device = device(id) else { throw AudioError(action: L("микрофон отключён", "the microphone is disconnected"), status: kAudioHardwareBadDeviceError) }
        try AudioObject.system.set(kAudioHardwarePropertyDefaultInputDevice, to: device.id)
    }

    public func isMuted(_ id: String) -> Bool {
        guard let device = device(id) else { return false }
        let switches = Self.switches(device)
        if !switches.isEmpty { return switches.allSatisfy { device.value(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, element: $0, default: UInt32(0)) != 0 } }
        return volumesBeforeMute[id] != nil && Self.volumes(device).allSatisfy { device.value(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, element: $0, default: Float(1)) == 0 }
    }

    public func setMuted(_ isMuted: Bool, _ id: String) throws {
        guard let device = device(id) else { throw AudioError(action: L("микрофон отключён", "the microphone is disconnected"), status: kAudioHardwareBadDeviceError) }
        let switches = Self.switches(device)
        if !switches.isEmpty {
            for element in switches { try device.set(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, element: element, to: UInt32(isMuted ? 1 : 0)) }
            return
        }
        let volumes = Self.volumes(device)
        guard let first = volumes.first else { throw AudioError(action: L("у микрофона нет выключателя", "the microphone has no switch"), status: noErr) }
        var remembered = VolumeMemory(volumes: volumesBeforeMute)
        let level = remembered.level(for: id, muting: isMuted, current: device.value(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, element: first, default: Float(1)))
        volumesBeforeMute = remembered.volumes
        for element in volumes { try device.set(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, element: element, to: level) }
    }

    private static func switches(_ device: AudioObject) -> [UInt32] { device.controls(kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput) }
    private static func volumes(_ device: AudioObject) -> [UInt32] { device.controls(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput) }
}

/// Where the volume of a microphone stood before it was turned down to zero.
nonisolated struct VolumeMemory: Equatable {
    var volumes: [String: Float]

    /// The volume to set. Remembers it when muting and forgets it when the microphone is back.
    mutating func level(for id: String, muting: Bool, current: Float) -> Float {
        guard muting else { return volumes.removeValue(forKey: id) ?? (current > 0 ? current : 1) }
        // Only the first time. A call app may nudge the volume while the microphone is muted, and that nudge would be
        // restored later instead of the real level.
        if volumes[id] == nil { volumes[id] = current > 0 ? current : 1 }
        return 0
    }
}
