import AppKit
import AudioToolbox
import CoreAudio

// How often does Core Audio make a tap that mutes the app and delivers nothing? This makes the same tap as Ricasso again and again
// and counts. The results go to /tmp/taps.txt. See taps.sh.

let rounds = Int(ProcessInfo.processInfo.environment["ROUNDS"] ?? "") ?? 100
FileManager.default.createFile(atPath: "/tmp/taps.txt", contents: nil)
let file = FileHandle(forWritingAtPath: "/tmp/taps.txt")!
func say(_ text: String) { file.write(Data((text + "\n").utf8)) }

func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func inputStreams(of device: AudioObjectID) -> [AudioObjectID] {
    var address = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
    var streams = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(device, &address, 0, nil, &size, &streams)
    return streams
}

func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
    var (address, size, value) = (address(selector), UInt32(4), UInt32(0))
    AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
    return value
}

let system = AudioObjectID(kAudioObjectSystemObject)
let output = AudioObjectID(number(system, kAudioHardwarePropertyDefaultOutputDevice))
let outputUID: String = {
    var (address, size) = (address(kAudioDevicePropertyDeviceUID), UInt32(MemoryLayout<CFString?>.size))
    var value: Unmanaged<CFString>?
    AudioObjectGetPropertyData(output, &address, 0, nil, &size, &value)
    return value?.takeRetainedValue() as String? ?? ""
}()

/// What has come in, counted on the audio thread.
nonisolated(unsafe) var calls = 0
nonisolated(unsafe) var firstSound = 0
nonisolated(unsafe) var peaks = [Float](repeating: 0, count: 8)
func reset() { (calls, firstSound) = (0, 0); for index in peaks.indices { peaks[index] = 0 } }
func told() -> String { "\(calls) calls, the first sound at \(firstSound), peaks \(peaks.prefix(3).map { String(format: "%.3f", $0) }.joined(separator: " "))" }

/// Like `PlayingTap.leaveOwnInputsOff`.
func leaveOwnInputsOff(_ device: AudioObjectID, _ ioProc: AudioDeviceIOProcID) {
    let count = inputStreams(of: device).count
    guard count > 1 else { return }
    let size = MemoryLayout<AudioHardwareIOProcStreamUsage>.size + (count - 1) * MemoryLayout<UInt32>.size
    let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
    defer { raw.deallocate() }
    raw.initializeMemory(as: UInt8.self, repeating: 0, count: size)
    let usage = raw.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
    usage.pointee.mIOProc = unsafeBitCast(ioProc, to: UnsafeMutableRawPointer.self)
    usage.pointee.mNumberStreams = UInt32(count)
    let flags = raw.advanced(by: MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!).assumingMemoryBound(to: UInt32.self)
    for index in 0..<count { flags[index] = index == count - 1 ? 1 : 0 }
    var address = address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
    AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(size), raw)
}

/// One tap, half a second long. `waits` is what Ricasso does: the device starts with the first sound of the app and not before.
func round(_ index: Int, waits: Bool) -> Bool {
    var pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.example.tone").first!.processIdentifier
    var process = AudioObjectID(0)
    var (translate, size) = (address(kAudioHardwarePropertyTranslatePIDToProcessObject), UInt32(4))
    AudioObjectGetPropertyData(system, &translate, 4, &pid, &size, &process)
    let wasPlaying = number(process, kAudioProcessPropertyIsRunningOutput)

    let description = CATapDescription(stereoMixdownOfProcesses: [process])
    description.isPrivate = true
    description.muteBehavior = .mutedWhenTapped
    var tap = AudioObjectID(0)
    let made = AudioHardwareCreateProcessTap(description, &tap)
    let settings: [String: Any] = [
        kAudioAggregateDeviceNameKey: "Taps", kAudioAggregateDeviceUIDKey: "taps." + UUID().uuidString, kAudioAggregateDeviceMainSubDeviceKey: outputUID,
        kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: waits,
        kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
    ]
    var aggregate = AudioObjectID(0)
    let joined = AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate)
    let streamsAtFirst = inputStreams(of: aggregate).count
    reset()
    var ioProc: AudioDeviceIOProcID?
    AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, nil) { _, input, _, _, _ in
        calls += 1
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        for (index, buffer) in buffers.enumerated() where index < peaks.count {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for sample in 0..<Int(buffer.mDataByteSize) / 4 { peaks[index] = max(peaks[index], abs(data[sample])) }
        }
        if firstSound == 0, let last = buffers.indices.last, last < peaks.count, peaks[last] > 0.001 { firstSound = calls }
    }
    leaveOwnInputsOff(aggregate, ioProc!)
    let started = AudioDeviceStart(aggregate, ioProc)
    Thread.sleep(forTimeInterval: 0.5)
    let isHeard = firstSound > 0
    if !isHeard {
        say("#\(index) \(waits ? "waits for the sound" : "starts at once"): DEAF. Results \(made) \(joined) \(started), the app was playing: \(wasPlaying), input streams \(streamsAtFirst), now \(inputStreams(of: aggregate).count). \(told())")
        Thread.sleep(forTimeInterval: 2)
        say("    two seconds later: \(told())")
        reset()
        AudioDeviceStop(aggregate, ioProc)
        AudioDeviceStart(aggregate, ioProc)
        Thread.sleep(forTimeInterval: 0.5)
        say("    stopped and started: \(told())")
    } else if index < 2 {
        say("#\(index): heard. \(told())")
    }
    AudioDeviceStop(aggregate, ioProc)
    AudioDeviceDestroyIOProcID(aggregate, ioProc!)
    AudioHardwareDestroyAggregateDevice(aggregate)
    AudioHardwareDestroyProcessTap(tap)
    Thread.sleep(forTimeInterval: Double.random(in: 0.05...0.25))
    return isHeard
}

typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @Sendable @convention(block) (Bool) -> Void) -> Void
let request = unsafeBitCast(dlsym(dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW), "TCCAccessRequest"), to: Request.self)
request("kTCCServiceAudioCapture" as CFString, nil) { isGranted in
    Thread.detachNewThread {
        say("granted: \(isGranted), output \(outputUID) with \(inputStreams(of: output).count) input streams")
        var deaf = [true: 0, false: 0]
        for index in 0..<rounds { for waits in [true, false] where !round(index, waits: waits) { deaf[waits]! += 1 } }
        say("DONE. Of \(rounds) taps that wait for the sound \(deaf[true]!) were deaf, of \(rounds) that start at once \(deaf[false]!).")
        exit(0)
    }
}
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
