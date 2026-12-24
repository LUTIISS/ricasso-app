import AppKit
import AVFoundation

// An app that hums, so that Ricasso has something to turn down. While the file /tmp/tone-rests is there, it is quiet.

let engine = AVAudioEngine()
let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
nonisolated(unsafe) var phase = 0.0
let source = AVAudioSourceNode(format: format) { _, _, frames, buffers in
    let list = UnsafeMutableAudioBufferListPointer(buffers)
    for frame in 0..<Int(frames) {
        let sample = Float(sin(phase) * 0.5)
        phase = (phase + 2 * .pi * 440 / 48_000).truncatingRemainder(dividingBy: 2 * .pi)
        for buffer in list { buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample }
    }
    return noErr
}
engine.attach(source)
engine.connect(source, to: engine.mainMixerNode, format: format)
try engine.start()

let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
    let shouldRest = FileManager.default.fileExists(atPath: "/tmp/tone-rests")
    if shouldRest, engine.isRunning { engine.stop() }
    if !shouldRest, !engine.isRunning { try? engine.start() }
}
RunLoop.main.add(timer, forMode: .common)
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.run()
