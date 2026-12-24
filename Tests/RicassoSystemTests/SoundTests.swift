import CoreAudio
import Foundation
@testable import RicassoSystem
import Testing

@Suite struct AppIdentityTests {
    @Test(arguments: [
        ("/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", "/Applications/Google Chrome.app"),
        ("/Applications/Telegram.app/Contents/MacOS/Telegram", "/Applications/Telegram.app"),
        ("/System/Applications/Music.app/Contents/MacOS/Music", "/System/Applications/Music.app"),
    ])
    func `helpers belong to the app they live in`(path: String, app: String) {
        #expect(AppIdentity.appURL(for: path)?.path == app)
    }

    @Test func `a command without an app has no icon of its own`() {
        #expect(AppIdentity.appURL(for: "/usr/bin/afplay") == nil)
        #expect(AppIdentity.appURL(for: nil) == nil)
    }

    @Test func `a FaceTime call is called FaceTime`() throws {
        let app = try #require(AppIdentity.serviceApp(for: "/usr/libexec/avconferenced"))
        #expect(Bundle(url: app)?.bundleIdentifier == "com.apple.FaceTime")
        #expect(AppIdentity.serviceApp(for: "/usr/libexec/other") == nil)
    }

    @Test func `system services do not get a fader`() {
        #expect(AppIdentity.isSystemService(URL(filePath: "/System/Library/CoreServices/ControlCenter.app")))
        #expect(!AppIdentity.isSystemService(URL(filePath: "/System/Applications/Music.app")))
    }

    @Test func `processes of other accounts and this app are left out`() {
        #expect(AppIdentity.of(process: 1) == nil)
        #expect(AppIdentity.of(process: getpid()) == nil)
        #expect(AppIdentity.of(process: -1) == nil)
        #expect(AppIdentity.owner(of: getpid()) == getuid())
        #expect(AppIdentity.owner(of: 1) == 0)
    }
}

@Suite struct RendererTests {
    /// Runs one buffer through the renderer. Inputs and outputs are streams of interleaved samples.
    func render(_ renderer: Renderer, inputs: [(channels: Int, samples: [Float])], outputs: [Int], frames: Int) -> [[Float]] {
        let input = AudioBufferList.allocate(maximumBuffers: max(inputs.count, 1))
        let output = AudioBufferList.allocate(maximumBuffers: max(outputs.count, 1))
        output.count = outputs.count
        defer {
            for buffer in input { buffer.mData?.deallocate() }
            for buffer in output { buffer.mData?.deallocate() }
            free(input.unsafeMutablePointer)
            free(output.unsafeMutablePointer)
        }
        if inputs.isEmpty { input[0] = AudioBuffer(mNumberChannels: 0, mDataByteSize: 0, mData: nil) }
        for (index, stream) in inputs.enumerated() {
            let data = UnsafeMutablePointer<Float>.allocate(capacity: stream.samples.count)
            data.initialize(from: stream.samples, count: stream.samples.count)
            input[index] = AudioBuffer(mNumberChannels: UInt32(stream.channels), mDataByteSize: UInt32(stream.samples.count * 4), mData: data)
        }
        for (index, channels) in outputs.enumerated() {
            let data = UnsafeMutablePointer<Float>.allocate(capacity: channels * frames)
            // Garbage from the previous buffer: it must not be heard.
            data.initialize(repeating: 9, count: channels * frames)
            output[index] = AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(channels * frames * 4), mData: data)
        }
        renderer.render(from: input.unsafePointer, to: output.unsafeMutablePointer)
        return output.map { buffer in
            Array(UnsafeBufferPointer(start: buffer.mData!.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / 4))
        }
    }

    let stereo = Renderer.Route.stereo(StereoLayout(streamChannels: [2], preferred: (1, 2)))

    func route(_ streams: [Int], _ left: Int = 1, _ right: Int = 2) -> Renderer.Route { .stereo(StereoLayout(streamChannels: streams, preferred: (left, right))) }
    let ones: [Float] = [1, -1, 1, -1, 1, -1, 1, -1]

    @Test func `the volume slides in without a jump and then holds`() {
        let renderer = Renderer(gain: 0.5, route: stereo)
        #expect(render(renderer, inputs: [(2, ones)], outputs: [2], frames: 4) == [[0.125, -0.125, 0.25, -0.25, 0.375, -0.375, 0.5, -0.5]])
        #expect(render(renderer, inputs: [(2, ones)], outputs: [2], frames: 4) == [[0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, -0.5]])
    }

    @Test func `a muted app is silent`() {
        let renderer = Renderer(gain: 0, route: stereo)
        #expect(render(renderer, inputs: [(2, ones)], outputs: [2], frames: 4) == [[Float](repeating: 0, count: 8)])
    }

    @Test func `the first sound that comes through is noticed, muted or not, and silence is not`() {
        for gain: Float in [0.5, 0] {
            let renderer = Renderer(gain: gain, route: stereo)
            _ = render(renderer, inputs: [], outputs: [2], frames: 2)
            _ = render(renderer, inputs: [(2, [0, 0, 0, 0])], outputs: [2], frames: 2)
            #expect(!renderer.hasHeard)
            // A microphone is no proof: it stands before the sound of the app.
            _ = render(renderer, inputs: [(1, [7, 7]), (2, [0, 0, 0, 0])], outputs: [2], frames: 2)
            #expect(!renderer.hasHeard)
            _ = render(renderer, inputs: [(2, [0, 0, 0, 0.001])], outputs: [2], frames: 2)
            #expect(renderer.hasHeard)
            _ = render(renderer, inputs: [(2, [0, 0, 0, 0])], outputs: [2], frames: 2)
            #expect(renderer.hasHeard)
            renderer.forget()
            #expect(!renderer.hasHeard)
        }
    }

    @Test func `on a display with eight speakers stereo goes to its two channels, the rest stays silent`() {
        let renderer = Renderer(gain: 1, route: route([8], 3, 4))
        _ = render(renderer, inputs: [(2, [1, -1])], outputs: [8], frames: 1)
        #expect(render(renderer, inputs: [(2, [1, -1])], outputs: [8], frames: 1) == [[0, 0, 1, -1, 0, 0, 0, 0]])
    }

    @Test func `left and right can live in different streams`() {
        let renderer = Renderer(gain: 1, route: route([1, 1]))
        _ = render(renderer, inputs: [(2, [1, -1])], outputs: [1, 1], frames: 1)
        #expect(render(renderer, inputs: [(2, [1, -1])], outputs: [1, 1], frames: 1) == [[1], [-1]])
    }

    @Test func `a headset in a call has one channel and gets both sides`() {
        let renderer = Renderer(gain: 1, route: route([1]))
        _ = render(renderer, inputs: [(2, [1, 0.5])], outputs: [1], frames: 1)
        #expect(render(renderer, inputs: [(2, [1, 0.5])], outputs: [1], frames: 1) == [[0.75]])
    }

    @Test func `the microphone of a headset is never mixed into the sound`() {
        let renderer = Renderer(gain: 1, route: stereo)
        let microphone: (Int, [Float]) = (1, [7, 7])
        _ = render(renderer, inputs: [microphone, (2, [1, -1, 1, -1])], outputs: [2], frames: 2)
        #expect(render(renderer, inputs: [microphone, (2, [1, -1, 1, -1])], outputs: [2], frames: 2) == [[1, -1, 1, -1]])
    }

    @Test func `a stream is copied channel by channel, surround stays surround`() {
        let renderer = Renderer(gain: 0.5, route: .stream(0))
        let frame: [Float] = [1, 2, 3, 4, 5, 6, 7, 8]
        _ = render(renderer, inputs: [(8, frame)], outputs: [8], frames: 1)
        #expect(render(renderer, inputs: [(8, frame)], outputs: [8], frames: 1) == [frame.map { $0 / 2 }])
        #expect(render(renderer, inputs: [(8, frame)], outputs: [2], frames: 1) == [[0.5, 1]])
    }

    @Test func `a headset that turns from stereo into one channel in the middle of the sound stays within its buffer`() {
        // The layout still says "two channels", the buffer already has one. The guard after it must stay untouched.
        let renderer = Renderer(gain: 1, route: stereo)
        let input = AudioBufferList.allocate(maximumBuffers: 1)
        let output = AudioBufferList.allocate(maximumBuffers: 1)
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: 8)
        samples.initialize(repeating: 1, count: 8)
        let memory = UnsafeMutablePointer<Float>.allocate(capacity: 5)
        memory.initialize(repeating: -7, count: 5)
        defer {
            samples.deallocate()
            memory.deallocate()
            free(input.unsafeMutablePointer)
            free(output.unsafeMutablePointer)
        }
        input[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 32, mData: samples)
        output[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 16, mData: memory)
        for _ in 0..<2 { renderer.render(from: input.unsafePointer, to: output.unsafeMutablePointer) }
        #expect(Array(UnsafeBufferPointer(start: memory, count: 5)) == [1, 1, 1, 1, -7])
    }

    @Test func `with nothing coming in the output is silence, not garbage`() {
        #expect(render(Renderer(gain: 1, route: stereo), inputs: [], outputs: [2], frames: 2) == [[0, 0, 0, 0]])
    }

    @Test func `a device without the promised channels does not crash`() {
        #expect(render(Renderer(gain: 1, route: route([])), inputs: [(2, [1, 1])], outputs: [], frames: 1).isEmpty)
    }
}

@Suite(.serialized) struct DeviceTests {
    @Test func `a released listener falls silent, a kept one goes on`() async throws {
        var kept = 0
        var released = 0
        let listener = AudioListener(.system, kAudioHardwarePropertyDevices) { kept += 1 }
        do { _ = AudioListener(.system, kAudioHardwarePropertyDevices) { released += 1 } }
        // A private device that nobody but this process can see, without any sound in it.
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Ricasso test", kAudioAggregateDeviceUIDKey: AudioObject.ownPrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "устройство не создаётся")
        try await Task.sleep(for: .milliseconds(400))
        AudioHardwareDestroyAggregateDevice(device)
        try await Task.sleep(for: .milliseconds(400))
        #expect(kept > 0)
        #expect(released == 0)
        withExtendedLifetime(listener) {}
    }

    @Test func `the devices Ricasso makes for itself are not offered to anybody`() throws {
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Ricasso test", kAudioAggregateDeviceUIDKey: AudioObject.ownPrefix + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "устройство не создаётся")
        defer { AudioHardwareDestroyAggregateDevice(device) }
        #expect(AudioObject(id: device).isOwn)
        #expect(!SystemSound().outputs.contains { $0.name == "Ricasso test" })
    }

    @Test func `the devices of this Mac are listed by name, the current one among them`() throws {
        let sound = SystemSound()
        guard let current = sound.currentOutputID else { return }
        #expect(sound.outputs.contains { $0.id == current })
        #expect(sound.outputs.allSatisfy { !$0.name.isEmpty })
        #expect(Set(sound.outputs.map(\.id)).count == sound.outputs.count)
    }

    @Test func `the microphones of this Mac are listed, the current one among them`() throws {
        let system = SystemMicrophones()
        guard let current = system.currentID else { return }
        #expect(system.microphones.contains { $0.id == current })
    }

    @Test func `an unknown device is an error, not a silent failure`() {
        #expect(throws: AudioError.self) { try SystemSound().selectOutput("no-such-device") }
        #expect(throws: AudioError.self) { try SystemMicrophones().select("no-such-device") }
        #expect(throws: AudioError.self) { try SystemMicrophones().setMuted(true, "no-such-device") }
    }

    /// An app that mentions the microphone is asked about it as soon as it plays on a headset, and the sound of the whole
    /// headset stands still until somebody answers.
    @Test func `the app never asks for the microphone`() throws {
        let packaging = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Packaging").standardized
        for path in ["Info.plist", "en.lproj/InfoPlist.strings", "ru.lproj/InfoPlist.strings"] {
            let text = try String(contentsOf: packaging.appending(path: path), encoding: .utf8)
            #expect(!text.contains("NSMicrophoneUsageDescription"), "\(path)")
            #expect(text.contains("NSAudioCaptureUsageDescription"), "\(path)")
        }
    }

    @Test func `errors of Core Audio are readable`() {
        #expect(AudioError.code(kAudioHardwareBadObjectError) == "!obj")
        #expect(AudioError.code(-50) == "-50")
    }
}
