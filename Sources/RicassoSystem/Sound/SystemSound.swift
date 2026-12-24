import AudioToolbox
import CoreAudio
import Foundation
import RicassoCore

/// Apps that play, devices they play on, and the volume of both.
public final class SystemSound: SoundSystem {
    public var onChange: () -> Void = {}

    private var systemListeners: [AudioListener] = []
    private var processListeners: [AudioObject: [AudioListener]] = [:]
    private var outputListeners: [AudioListener] = []
    private var formatListeners: [AudioObject: [AudioListener]] = [:]
    private var formats: [AudioObject: Format] = [:]
    private lazy var changed = Coalescer { [weak self] in self?.update() }

    private var identities: [AudioObject: AppIdentity?] = [:]
    private var names: [String: String] = [:]
    private var known: [String: AppSound] = [:]
    private var watchedOutput: AudioObject?
    /// What does not change while a device is connected.
    private var devices: [AudioObject: SoundDevice] = [:]
    private var expiry: Task<Void, Never>?

    private struct Format: Equatable {
        var shape: OutputShape
        var sampleRate: Double

        init(_ output: AudioObject) {
            shape = output.outputShape
            sampleRate = output.value(kAudioDevicePropertyNominalSampleRate, default: Double(0))
        }
    }

    private let taps = TapKeeper(shape: { $0.outputShape }) { kind, processes, gain in
        try PlayingTap(kind: kind, processes: processes, shape: kind.output.outputShape, gain: gain)
    }

    public init() {
        taps.onDoubt = { Journal.trouble("sound: nothing came through from \($0), once more") }
        listen()
        read()
    }

    // MARK: Following macOS

    private func listen() {
        let system = AudioObject.system
        systemListeners = [kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice].map { selector in
            AudioListener(system, selector) { [weak self] in self?.changed.signal() }
        }
        // The sound server restarts now and then, and forgets everybody who was listening.
        systemListeners.append(AudioListener(system, kAudioHardwarePropertyServiceRestarted) { [weak self] in self?.restart() })
    }

    /// After the sound server was restarted or the Mac woke up: nothing from before can be trusted.
    public func restart() {
        Journal.note("sound: starting over")
        taps.forget()
        identities = [:]
        processListeners = [:]
        outputListeners = []
        formatListeners = [:]
        formats = [:]
        devices = [:]
        watchedOutput = nil
        listen()
        update()
    }

    /// Reads the state right now, for a panel that is about to be shown.
    public func look() { read() }

    private func update() {
        read()
        onChange()
    }

    private func read() {
        let processes = Set(AudioObject.system.objects(kAudioHardwarePropertyProcessObjectList))
        identities = identities.filter { processes.contains($0.key) }
        processListeners = processListeners.filter { processes.contains($0.key) }

        var found: [String: AppSound] = [:]
        for process in processes {
            if identities[process] == nil {
                identities[process] = .some(AppIdentity.of(process: process.value(kAudioProcessPropertyPID, default: pid_t(-1))))
            }
            guard let identity = identities[process] ?? nil else { continue }
            if processListeners[process] == nil {
                // "Is running output" can be read but never announces a change. These two do.
                processListeners[process] = [
                    AudioListener(process, kAudioProcessPropertyIsRunning) { [weak self] in self?.changed.signal() },
                    AudioListener(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput) { [weak self] in self?.changed.signal() },
                ]
            }
            names[identity.id] = identity.name
            var app = found[identity.id] ?? AppSound()
            app.processes.insert(process)
            if process.value(kAudioProcessPropertyIsRunningOutput, default: UInt32(0)) != 0 {
                app.isPlaying = true
                app.outputs.formUnion(process.objects(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput).filter { !$0.isOwn })
                app.inputs.formUnion(process.objects(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput))
            }
            found[identity.id] = app
        }
        known = found
        let present = AudioObject.system.objects(kAudioHardwarePropertyDevices)
        devices = devices.filter { present.contains($0.key) }
        for device in present where devices[device] == nil && device.isUsable(for: kAudioObjectPropertyScopeOutput) { devices[device] = device.soundDevice }
        watchOutput()
        taps.update(apps: found, defaultOutput: currentOutput)
        tapsChanged()
    }

    private func watchOutput() {
        let output = currentOutput
        guard output != watchedOutput else { return }
        watchedOutput = output
        outputListeners = output.map { output in
            [Self.mainVolume, kAudioDevicePropertyMute].map { selector in
                AudioListener(output, selector, kAudioObjectPropertyScopeOutput) { [weak self] in self?.changed.signal() }
            }
        } ?? []
    }

    /// Follows the devices that taps run on, and comes back when a tap has outlived its reason.
    private func tapsChanged() {
        let outputs = taps.outputs
        formatListeners = formatListeners.filter { outputs.contains($0.key) }
        formats = formats.filter { outputs.contains($0.key) }
        for output in outputs where formatListeners[output] == nil {
            formats[output] = Format(output)
            let rebuild: () -> Void = { [weak self] in
                // Our own aggregate can stir the device as well. Only a real change is a reason to build anew.
                guard let self, formats[output] != Format(output) else { return }
                formats[output] = Format(output)
                taps.rebuild(on: output)
                changed.signal()
            }
            formatListeners[output] = [
                AudioListener(output, kAudioDevicePropertyNominalSampleRate, onChange: rebuild),
                AudioListener(output, kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeOutput, onChange: rebuild),
            ]
        }
        expiry?.cancel()
        expiry = taps.nextExpiry.map { date in
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(date.timeIntervalSinceNow, 0) + 0.05))
                guard !Task.isCancelled else { return }
                self?.taps.expire()
                self?.tapsChanged()
            }
        }
    }

    // MARK: Apps

    public var apps: [SoundingApp] {
        known.map { SoundingApp(id: $0.key, name: names[$0.key] ?? $0.key, isPlaying: $0.value.isPlaying) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public var capturePermission: CapturePermission { AudioCaptureConsent.state }

    public func requestCapturePermission() async -> CapturePermission { await AudioCaptureConsent.request() }

    public func setGain(_ gain: Float, for appID: String) throws {
        let before = taps.tappedApps
        defer {
            for id in taps.tappedApps.subtracting(before) { Journal.note("sound: \(id) goes through Ricasso") }
            tapsChanged()
        }
        do {
            try taps.setGain(gain, for: appID)
        } catch {
            Journal.trouble("sound: \(appID): \(error.localizedDescription)")
            throw error
        }
    }

    public func releaseAll() {
        taps.releaseAll()
        tapsChanged()
    }

    // MARK: Outputs

    /// The same volume that the keys on the keyboard change.
    private static let mainVolume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    private var currentOutput: AudioObject? {
        let id = AudioObject.system.value(kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(kAudioObjectUnknown))
        return id == kAudioObjectUnknown ? nil : AudioObject(id: id)
    }

    public var outputs: [SoundDevice] { devices.sorted { $0.key.id < $1.key.id }.map(\.value) }

    public var currentOutputID: String? { currentOutput?.string(kAudioDevicePropertyDeviceUID) }

    public var outputVolume: Double? {
        guard let output = currentOutput, output.canSet(Self.mainVolume, kAudioObjectPropertyScopeOutput) else { return nil }
        return output.read(Self.mainVolume, kAudioObjectPropertyScopeOutput, default: Float(0)).map(Double.init)
    }

    public var isOutputMuted: Bool {
        guard let output = currentOutput else { return false }
        let controls = output.controls(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        return !controls.isEmpty && controls.allSatisfy { output.value(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, element: $0, default: UInt32(0)) != 0 }
    }

    public func selectOutput(_ id: String) throws {
        guard let device = AudioObject.device(uid: id) else { throw AudioError(action: L("устройство отключено", "the device is disconnected"), status: kAudioHardwareBadDeviceError) }
        try AudioObject.system.set(kAudioHardwarePropertyDefaultOutputDevice, to: device.id)
    }

    public func setOutputVolume(_ volume: Double) throws {
        try currentOutput?.set(Self.mainVolume, kAudioObjectPropertyScopeOutput, to: Float(volume))
    }

    public func setOutputMuted(_ isMuted: Bool) throws {
        guard let output = currentOutput else { return }
        let controls = output.controls(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        guard !controls.isEmpty else { throw AudioError(action: L("у этого устройства нет выключателя звука", "this device has no mute switch"), status: noErr) }
        for control in controls { try output.set(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, element: control, to: UInt32(isMuted ? 1 : 0)) }
    }
}

extension AudioObject {
    static func device(uid: String) -> AudioObject? {
        system.objects(kAudioHardwarePropertyDevices).first { $0.string(kAudioDevicePropertyDeviceUID) == uid }
    }

    var isOwn: Bool { string(kAudioDevicePropertyDeviceUID)?.hasPrefix(Self.ownPrefix) == true }

    /// Has channels in this direction, and is a thing a person would choose: not a hidden device and not one of ours.
    func isUsable(for scope: Scope) -> Bool {
        guard streamChannels(scope).contains(where: { $0 > 0 }) else { return false }
        if value(kAudioDevicePropertyIsHidden, default: UInt32(0)) != 0 { return false }
        if value(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope, default: UInt32(1)) == 0 { return false }
        return !isOwn
    }

    var soundDevice: SoundDevice? {
        guard let uid = string(kAudioDevicePropertyDeviceUID), let name = string(kAudioObjectPropertyName) else { return nil }
        return SoundDevice(id: uid, name: name, kind: kind)
    }

    var kind: SoundDevice.Kind {
        switch value(kAudioDevicePropertyTransportType, default: UInt32(0)) {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .headphones
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt: .display
        case kAudioDeviceTransportTypeUSB: (string(kAudioObjectPropertyName) ?? "").localizedCaseInsensitiveContains("display") ? .display : .usb
        case kAudioDeviceTransportTypeAirPlay: .airPlay
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: .virtual
        default: .other
        }
    }
}
