import CoreAudio
import Foundation
import RicassoCore
import Synchronization

/// Takes the sound of one app, changes its volume and plays it on the same device.
///
/// macOS has no volume per app. A process tap mutes the app and hands its sound over; a private aggregate device joins
/// the tap with the real output, so both run on one clock. When this object or the whole Ricasso is gone, macOS removes
/// both and the app is heard directly again.
///
/// A muted app goes the same way, with a volume of zero. A tap that only mutes and is read by nobody would be simpler, and
/// macOS has a name for it, but on macOS 27 the app goes on playing at full volume.
final class PlayingTap: AppTapping {
    private let tap: ProcessTap
    private let renderer: Renderer
    private var aggregate = AudioObject(id: kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?

    init(kind: TapKind, processes: Set<AudioObject>, shape: OutputShape, gain: Float) throws {
        guard let outputUID = kind.output.string(kAudioDevicePropertyDeviceUID) else {
            throw AudioError(action: L("у выхода нет имени", "the output has no name"), status: kAudioHardwareBadDeviceError)
        }
        let ids = processes.map(\.id)
        switch kind {
        case .stream(_, let index):
            tap = try ProcessTap(CATapDescription(processes: ids, deviceUID: outputUID, stream: UInt(index)))
            renderer = Renderer(gain: gain, route: .stream(index))
        case .mixdown:
            tap = try ProcessTap(CATapDescription(stereoMixdownOfProcesses: ids))
            renderer = Renderer(gain: gain, route: .stereo(shape.stereo))
        }
        do {
            try start(on: outputUID)
        } catch {
            stop()
            throw error
        }
    }

    isolated deinit { stop() }

    var gain: Float {
        get { renderer.gain }
        set { renderer.gain = newValue }
    }

    var hasHeard: Bool { renderer.hasHeard }

    func follow(_ processes: Set<AudioObject>) throws { try tap.follow(processes) }

    /// Started anew, the device waits for the first sound of the app and does not run before. Without this it would run on
    /// in silence, and the Mac would not fall asleep.
    func rest() throws {
        guard let ioProc else { return }
        AudioDeviceStop(aggregate.id, ioProc)
        renderer.forget()
        try check(AudioDeviceStart(aggregate.id, ioProc), L("звук не запускается", "the sound does not start"))
    }

    private func start(on outputUID: String) throws {
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Ricasso",
            kAudioAggregateDeviceUIDKey: AudioObject.ownPrefix + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tap.uid,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        var id = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &id), L("не создаётся общий выход", "the combined output cannot be made"))
        aggregate = AudioObject(id: id)
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, id, nil, renderer.block), L("не создаётся обработчик звука", "the sound handler cannot be made"))
        leaveOwnInputsOff()
        try check(AudioDeviceStart(id, ioProc), L("звук не запускается", "the sound does not start"))
    }

    /// A headset is an output and a microphone in one. Without this the aggregate would open its microphone too, and the
    /// orange dot would light up because of a volume fader.
    private func leaveOwnInputsOff() {
        guard let ioProc else { return }
        let streams = aggregate.objects(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput).count
        guard streams > 1 else { return }
        let size = MemoryLayout<AudioHardwareIOProcStreamUsage>.size + (streams - 1) * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        let usage = raw.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        usage.pointee.mIOProc = unsafeBitCast(ioProc, to: UnsafeMutableRawPointer.self)
        usage.pointee.mNumberStreams = UInt32(streams)
        let flags = raw.advanced(by: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!).assumingMemoryBound(to: UInt32.self)
        // The tap comes after the streams of the device itself.
        for index in 0..<streams { flags[index] = index == streams - 1 ? 1 : 0 }
        var address = AudioObject.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(aggregate.id, &address, 0, nil, UInt32(size), raw)
    }

    private func stop() {
        if let ioProc {
            AudioDeviceStop(aggregate.id, ioProc)
            AudioDeviceDestroyIOProcID(aggregate.id, ioProc)
        }
        ioProc = nil
        if aggregate.id != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate.id) }
        aggregate = AudioObject(id: kAudioObjectUnknown)
        // The tap goes last, with this object: that is the moment the app is heard directly again.
    }
}

/// The process tap itself: created, kept up to date, destroyed.
private final class ProcessTap {
    let uid: String
    private let object: AudioObject
    private var processes: Set<AudioObject>

    init(_ description: CATapDescription) throws {
        description.name = "Ricasso"
        description.isPrivate = true
        // Muted only while somebody reads the tap: if we ever stop, the app is loud, not silent.
        description.muteBehavior = .mutedWhenTapped
        var id = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &id), L("звук программы не перехватывается", "the sound of the app cannot be taken over"))
        object = AudioObject(id: id)
        uid = description.uuid.uuidString
        processes = Set(description.processes.map(AudioObject.init))
    }

    isolated deinit { AudioHardwareDestroyProcessTap(object.id) }

    func follow(_ newProcesses: Set<AudioObject>) throws {
        guard newProcesses != processes else { return }
        var address = AudioObject.address(kAudioTapPropertyDescription)
        var size = UInt32(MemoryLayout<Unmanaged<CATapDescription>?>.size)
        var current: Unmanaged<CATapDescription>?
        try check(AudioObjectGetPropertyData(object.id, &address, 0, nil, &size, &current), L("перехват не читается", "the tap cannot be read"))
        guard let description = current?.takeRetainedValue() else { return }
        description.processes = newProcesses.map(\.id)
        var updated = Unmanaged.passUnretained(description)
        try withExtendedLifetime(description) {
            try check(AudioObjectSetPropertyData(object.id, &address, 0, nil, size, &updated), L("перехват не меняется", "the tap cannot be changed"))
        }
        processes = newProcesses
    }
}

extension AudioObject {
    /// The aggregates Ricasso makes for itself. Never shown and never listened to.
    static let ownPrefix = "com.sergeyaik.ricasso."

    var outputShape: OutputShape {
        // Channels are counted from one, across all streams.
        let stereo = value(kAudioDevicePropertyPreferredChannelsForStereo, kAudioObjectPropertyScopeOutput, default: SIMD2<UInt32>(1, 2))
        return OutputShape(
            streamChannels: streamChannels(kAudioObjectPropertyScopeOutput), preferredStereo: (Int(stereo.x), Int(stereo.y)),
            isAggregate: value(kAudioDevicePropertyTransportType, default: UInt32(0)) == kAudioDeviceTransportTypeAggregate
        )
    }
}

/// Which channels of a device are left and right. A Studio Display has eight, and stereo belongs to two of them.
nonisolated struct StereoLayout: Equatable, Sendable {
    struct Channel: Equatable, Sendable {
        var stream: Int
        var index: Int
    }

    var left: Channel
    var right: Channel

    init(streamChannels: [Int], preferred: (left: Int, right: Int)) {
        left = Self.locate(preferred.left, in: streamChannels) ?? Channel(stream: 0, index: 0)
        right = Self.locate(preferred.right, in: streamChannels) ?? left
    }

    private static func locate(_ channel: Int, in streams: [Int]) -> Channel? {
        var first = 1
        for (stream, count) in streams.enumerated() {
            if (first..<first + count).contains(channel) { return Channel(stream: stream, index: channel - first) }
            first += count
        }
        return nil
    }
}

/// The part that runs on the audio thread: no locks, no memory, no Objective-C.
nonisolated final class Renderer: Sendable {
    /// Where the samples of the tap go.
    enum Route: Equatable, Sendable {
        /// A stereo mix to the left and right channel of the device.
        case stereo(StereoLayout)
        /// Every channel to its own place in this stream.
        case stream(Int)
    }

    private let target: Atomic<UInt32>
    private let heard = Atomic(false)
    private let route: Route
    /// The volume at the end of the previous buffer. Only the audio thread touches it.
    nonisolated(unsafe) private let state: UnsafeMutablePointer<Float>

    init(gain: Float, route: Route) {
        target = Atomic(gain.bitPattern)
        self.route = route
        state = .allocate(capacity: 1)
        // Starts silent and rises within the first buffer, so there is no click.
        state.initialize(to: 0)
    }

    deinit { state.deallocate() }

    var gain: Float {
        get { Float(bitPattern: target.load(ordering: .relaxed)) }
        set { target.store(newValue.bitPattern, ordering: .relaxed) }
    }

    /// Anything but zeros has come in since the start.
    var hasHeard: Bool { heard.load(ordering: .relaxed) }
    func forget() { heard.store(false, ordering: .relaxed) }

    var block: AudioDeviceIOBlock {
        { [self] _, input, _, output, _ in render(from: input, to: output) }
    }

    /// One stream of interleaved samples. Its size is read anew every time: a headset that goes into a call turns from
    /// two channels into one while the sound is running.
    private struct Samples {
        let data: UnsafeMutablePointer<Float>
        let channels: Int
        let frames: Int

        init?(_ buffer: AudioBuffer) {
            guard let data = buffer.mData, buffer.mNumberChannels > 0 else { return nil }
            self.data = data.assumingMemoryBound(to: Float.self)
            channels = Int(buffer.mNumberChannels)
            frames = Int(buffer.mDataByteSize) / (channels * MemoryLayout<Float>.size)
        }

        var isSilent: Bool {
            for index in 0..<frames * channels where data[index] != 0 { return false }
            return true
        }
    }

    func render(from input: UnsafePointer<AudioBufferList>, to output: UnsafeMutablePointer<AudioBufferList>) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outputs { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }

        let start = state.pointee
        let end = gain
        state.pointee = end
        // The tap is the last stream of the aggregate. The ones before it belong to the device and stay unread.
        guard let last = inputs.last, let source = Samples(last) else { return }
        if !heard.load(ordering: .relaxed), !source.isSilent { heard.store(true, ordering: .relaxed) }

        switch route {
        case .stereo(let layout):
            guard outputs.indices.contains(layout.left.stream), outputs.indices.contains(layout.right.stream),
                  let left = Samples(outputs[layout.left.stream]), let right = Samples(outputs[layout.right.stream]) else { return }
            stereo(source, left, min(layout.left.index, left.channels - 1), right, min(layout.right.index, right.channels - 1), from: start, to: end)
        case .stream(let index):
            guard outputs.indices.contains(index), let target = Samples(outputs[index]) else { return }
            copy(source, target, from: start, to: end)
        }
    }

    private func stereo(_ source: Samples, _ left: Samples, _ leftIndex: Int, _ right: Samples, _ rightIndex: Int, from start: Float, to end: Float) {
        let frames = min(source.frames, left.frames, right.frames)
        guard frames > 0 else { return }
        let isMono = left.data == right.data && leftIndex == rightIndex
        // The volume slides over the buffer: a jump would be heard as a crackle.
        let step = (end - start) / Float(frames)
        var gain = start
        for frame in 0..<frames {
            gain += step
            let first = source.data[frame * source.channels] * gain
            let second = source.channels > 1 ? source.data[frame * source.channels + 1] * gain : first
            if isMono {
                left.data[frame * left.channels + leftIndex] = (first + second) / 2
            } else {
                left.data[frame * left.channels + leftIndex] = first
                right.data[frame * right.channels + rightIndex] = second
            }
        }
    }

    private func copy(_ source: Samples, _ target: Samples, from start: Float, to end: Float) {
        let frames = min(source.frames, target.frames)
        guard frames > 0 else { return }
        let channels = min(source.channels, target.channels)
        let step = (end - start) / Float(frames)
        var gain = start
        for frame in 0..<frames {
            gain += step
            for channel in 0..<channels {
                target.data[frame * target.channels + channel] = source.data[frame * source.channels + channel] * gain
            }
        }
    }
}
