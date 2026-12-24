import CoreAudio
import Foundation
import RicassoCore

/// What one app is doing with sound right now, as Core Audio reports it.
nonisolated struct AppSound: Equatable, Sendable {
    var processes: Set<AudioObject> = []
    var isPlaying = false
    var outputs: Set<AudioObject> = []
    var inputs: Set<AudioObject> = []
}

/// The channels of an output device.
nonisolated struct OutputShape: Equatable, Sendable {
    var streamChannels: [Int]
    var preferredStereo: (left: Int, right: Int) = (1, 2)
    /// Several devices glued together in Audio MIDI Setup.
    var isAggregate = false

    static func == (one: OutputShape, other: OutputShape) -> Bool {
        one.streamChannels == other.streamChannels && one.preferredStereo == other.preferredStereo && one.isAggregate == other.isAggregate
    }

    var stereo: StereoLayout { StereoLayout(streamChannels: streamChannels, preferred: preferredStereo) }
}

/// How the sound of an app is taken over.
nonisolated enum TapKind: Hashable, Sendable {
    /// Everything the app plays, mixed down to stereo.
    case mixdown(AudioObject)
    /// Only what the app sends to one stream of one device, channel by channel.
    case stream(AudioObject, Int)

    var output: AudioObject {
        switch self {
        case .mixdown(let output), .stream(let output, _): output
        }
    }
}

/// Decides which taps an app needs. No Core Audio calls in here, so every rule can be tested.
nonisolated enum TapPlan {
    static func taps(for app: AppSound, gain: Float, defaultOutput: AudioObject?, shape: (AudioObject) -> OutputShape) throws -> [TapKind] {
        if gain == 1 { return [] }
        // A muted app is held between its sounds as well. Taking it over anew every time would let the first moment of
        // every sound through.
        guard app.isPlaying || gain == 0 else { return [] }

        let outputs = playedOutputs(of: app, defaultOutput: defaultOutput)
        for output in outputs where shape(output).isAggregate {
            // Core Audio does not nest such devices: the app would be muted with nowhere to play it back.
            throw AudioError(action: L("на составном устройстве громкость программ не меняется", "on a combined device the volume of apps cannot be changed"), status: noErr)
        }
        if outputs.count == 1, let output = outputs.first, shape(output).streamChannels.reduce(0, +) <= 2 { return [.mixdown(output)] }
        // Two reasons to take a stream and not a mix. On a device with many channels a mix arrives much quieter than the
        // original (12 dB on the eight speakers of a Studio Display). And an app that plays on two devices at once, a
        // call in the headset and a video on the speakers, has to stay on both.
        return outputs.map { .stream($0, shape($0).stereo.left.stream) }
    }

    /// Devices the app really plays on. Core Audio also lists the device of its microphone there, if that microphone
    /// has a headphone jack.
    static func playedOutputs(of app: AppSound, defaultOutput: AudioObject?) -> [AudioObject] {
        let played = app.outputs.subtracting(app.inputs)
        let known = played.isEmpty ? app.outputs : played
        if known.isEmpty { return defaultOutput.map { [$0] } ?? [] }
        if played.isEmpty, let defaultOutput, known.contains(defaultOutput) { return [defaultOutput] }
        return known.sorted { $0.id < $1.id }
    }
}
