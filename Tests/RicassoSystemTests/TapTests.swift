import CoreAudio
import Foundation
@testable import RicassoSystem
import Testing

private let speakers = AudioObject(id: 10)
private let headset = AudioObject(id: 20)
private let monitor = AudioObject(id: 30)
private let glued = AudioObject(id: 40)
private let usbMicrophone = AudioObject(id: 50)
private let chrome = AudioObject(id: 100)
private let helper = AudioObject(id: 101)

private func shape(_ output: AudioObject) -> OutputShape {
    switch output {
    case monitor: OutputShape(streamChannels: [8])
    case glued: OutputShape(streamChannels: [2, 2], isAggregate: true)
    default: OutputShape(streamChannels: [2])
    }
}

private func playing(on outputs: AudioObject..., recordingFrom inputs: [AudioObject] = [], processes: Set<AudioObject> = [chrome]) -> AppSound {
    AppSound(processes: processes, isPlaying: true, outputs: Set(outputs), inputs: Set(inputs))
}

@Suite struct TapPlanTests {
    func plan(_ app: AppSound, gain: Float = 0.5, defaultOutput: AudioObject? = speakers) throws -> [TapKind] {
        try TapPlan.taps(for: app, gain: gain, defaultOutput: defaultOutput, shape: shape)
    }

    @Test func `an app at full volume is left alone`() throws {
        #expect(try plan(playing(on: speakers), gain: 1).isEmpty)
    }

    @Test func `a quiet app is left alone, a muted one stays muted between its sounds`() throws {
        var app = playing(on: speakers)
        app.isPlaying = false
        #expect(try plan(app).isEmpty)
        #expect(try plan(app, gain: 0) == [.mixdown(speakers)])
        // Between its sounds an app does not say where it plays: it is waited for on the default output.
        app.outputs = []
        #expect(try plan(app, gain: 0, defaultOutput: headset) == [.mixdown(headset)])
        #expect(try plan(playing(on: monitor), gain: 0) == [.stream(monitor, 0)])
    }

    @Test func `on stereo devices the sound is mixed, on a display with eight speakers it is copied as it is`() throws {
        #expect(try plan(playing(on: speakers)) == [.mixdown(speakers)])
        #expect(try plan(playing(on: monitor), defaultOutput: monitor) == [.stream(monitor, 0)])
    }

    @Test func `an app that chose its own output keeps it`() throws {
        #expect(try plan(playing(on: headset)) == [.mixdown(headset)])
    }

    @Test func `a call in the headset and a video on the speakers both stay where they are`() throws {
        #expect(Set(try plan(playing(on: speakers, headset))) == [.stream(speakers, 0), .stream(headset, 0)])
    }

    @Test func `a microphone with a headphone jack is not mistaken for the output`() throws {
        #expect(try plan(playing(on: monitor, usbMicrophone, recordingFrom: [usbMicrophone])) == [.stream(monitor, 0)])
        // Unless the headphones really are plugged into it.
        #expect(try plan(playing(on: usbMicrophone, recordingFrom: [usbMicrophone])) == [.mixdown(usbMicrophone)])
    }

    @Test func `an app that does not say where it plays is met on the default output`() throws {
        #expect(try plan(playing()) == [.mixdown(speakers)])
        #expect(try plan(playing(), defaultOutput: nil).isEmpty)
    }

    @Test func `glued devices are refused in words, before the app falls silent`() {
        #expect(throws: AudioError.self) { try plan(playing(on: glued), defaultOutput: glued) }
    }
}

@Suite struct TapKeeperTests {
    final class Tap: AppTapping {
        let kind: TapKind
        var gain: Float
        var processes: Set<AudioObject>
        let journal: Journal
        let hasHeard: Bool

        init(_ kind: TapKind, _ processes: Set<AudioObject>, _ gain: Float, _ journal: Journal) {
            (self.kind, self.processes, self.gain, self.journal) = (kind, processes, gain, journal)
            hasHeard = journal.deaf == 0
            if !hasHeard { journal.deaf -= 1 }
            journal.events.append("start \(kind.name)")
            journal.alive.append(self)
        }

        isolated deinit { journal.events.append("stop \(kind.name)") }

        func follow(_ processes: Set<AudioObject>) throws { self.processes = processes }
        func rest() throws { journal.events.append("rest \(kind.name)") }
    }

    final class Journal {
        var events: [String] = []
        var now = Date(timeIntervalSinceReferenceDate: 0)
        var refusal: (any Error)?
        var attempts = 0
        /// So many of the next taps deliver nothing.
        var deaf = 0
        private var weakTaps: [() -> Tap?] = []
        var alive: [Tap] {
            get { weakTaps.compactMap { $0() } }
            set { if let last = newValue.last { weakTaps.append { [weak last] in last } } }
        }
    }

    let journal = Journal()
    let keeper: TapKeeper

    init() {
        let journal = journal
        keeper = TapKeeper(now: { journal.now }, shape: shape) { kind, processes, gain in
            journal.attempts += 1
            if let refusal = journal.refusal { throw refusal }
            return Tap(kind, processes, gain, journal)
        }
    }

    func show(_ app: AppSound?, on output: AudioObject = speakers) {
        keeper.update(apps: app.map { ["chrome": $0] } ?? [:], defaultOutput: output)
    }

    func wait(_ seconds: TimeInterval) {
        journal.now += seconds
        keeper.expire()
    }

    @Test func `the fader changes the volume without starting over`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        try keeper.setGain(0.3, for: "chrome")
        #expect(journal.events == ["start mixdown 10"])
        #expect(journal.alive.map(\.gain) == [0.3])
    }

    @Test func `when the output changes, the new tap starts before the old one goes`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        show(playing(on: headset), on: headset)
        #expect(journal.events == ["start mixdown 10", "start mixdown 20", "stop mixdown 10"])
    }

    @Test func `a hiccup in the sound does not let the full volume through`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        var paused = playing(on: speakers)
        paused.isPlaying = false
        show(paused)
        wait(5)
        show(playing(on: speakers))
        #expect(journal.events == ["start mixdown 10"])
    }

    @Test func `a long silence lets the app go, so that the Mac can fall asleep`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        var paused = playing(on: speakers)
        paused.isPlaying = false
        show(paused)
        #expect(keeper.nextExpiry != nil)
        wait(TapKeeper.quietTime)
        #expect(journal.alive.isEmpty)
        #expect(keeper.nextExpiry == nil)
        show(playing(on: speakers))
        #expect(journal.alive.map(\.gain) == [0.5])
    }

    /// macOS 26 does that now and then: the app is mute, and nobody has muted it.
    @Test func `a tap that swallows the sound is made anew half a second later`() throws {
        journal.deaf = 1
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        wait(0.4)
        #expect(journal.events == ["start mixdown 10"])
        wait(0.1)
        #expect(journal.events == ["start mixdown 10", "start mixdown 10", "stop mixdown 10"])
        #expect(journal.alive.map(\.gain) == [0.5])
        // The new one works, and nobody looks after it any more.
        wait(1)
        #expect(keeper.nextExpiry == nil)
        #expect(journal.events.count == 3)
    }

    @Test func `an app that plays silence is not taken over again and again`() throws {
        journal.deaf = 100
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        for _ in 0..<200 {
            show(playing(on: speakers))
            wait(0.5)
        }
        #expect(journal.attempts == 1 + TapKeeper.patience.count)
        #expect(keeper.nextExpiry == nil)
        #expect(journal.alive.count == 1)
        // After a pause it is another sound, and it is watched like the first.
        show(AppSound(processes: [chrome], outputs: [speakers]))
        show(playing(on: speakers))
        wait(0.5)
        #expect(journal.attempts == 2 + TapKeeper.patience.count)
    }

    @Test func `a muted app is not missed, and the moment it may be heard it is`() throws {
        journal.deaf = 1
        show(playing(on: speakers))
        try keeper.setGain(0, for: "chrome")
        wait(10)
        #expect(journal.events == ["start mixdown 10"])
        try keeper.setGain(0.5, for: "chrome")
        wait(0.5)
        #expect(journal.events == ["start mixdown 10", "start mixdown 10", "stop mixdown 10"])
    }

    @Test func `a new output gets its own time to prove itself`() throws {
        journal.deaf = 2
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        wait(0.4)
        show(playing(on: headset), on: headset)
        wait(0.2)
        #expect(journal.events == ["start mixdown 10", "start mixdown 20", "stop mixdown 10"])
        wait(0.3)
        #expect(journal.events.suffix(2) == ["start mixdown 20", "stop mixdown 20"])
    }

    @Test func `at full volume the app is let go a moment later`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        try keeper.setGain(1, for: "chrome")
        #expect(journal.alive.map(\.gain) == [1])
        wait(1)
        try keeper.setGain(0.9, for: "chrome")
        #expect(journal.events == ["start mixdown 10"])
        try keeper.setGain(1, for: "chrome")
        wait(TapKeeper.fullVolumeTime)
        #expect(journal.alive.isEmpty)
    }

    @Test func `a muted app is heard the moment it is unmuted`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0, for: "chrome")
        #expect(journal.alive.map(\.gain) == [0])
        try keeper.setGain(1, for: "chrome")
        #expect(journal.alive.map(\.gain) == [1])
        #expect(journal.events == ["start mixdown 10"])
    }

    /// Zero used to be a kind of its own: a tap that mutes and is read by nobody. On macOS 27 the app then plays at full volume.
    @Test func `the bottom of the fader is the same tap as everything above it, only silent`() throws {
        show(playing(on: speakers))
        for gain: Float in [0.5, 0.0001, 0, 0.0001] { try keeper.setGain(gain, for: "chrome") }
        #expect(journal.events == ["start mixdown 10"])
        #expect(journal.alive.map(\.gain) == [0.0001])
    }

    @Test func `a muted app that goes quiet is still held, but does not keep the Mac awake`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0, for: "chrome")
        var paused = AppSound(processes: [chrome])
        show(paused)
        #expect(journal.events == ["start mixdown 10"])
        wait(TapKeeper.quietTime - 1)
        #expect(journal.events == ["start mixdown 10"])
        wait(1)
        #expect(journal.events == ["start mixdown 10", "rest mixdown 10"])
        // Once is enough, and nothing more is planned.
        #expect(keeper.nextExpiry == nil)
        show(paused)
        #expect(journal.events.count == 2)
        // The next sound finds the tap in its place, and after it the tap rests again.
        show(playing(on: speakers))
        #expect(journal.events.count == 2)
        paused.outputs = []
        show(paused)
        wait(TapKeeper.quietTime)
        #expect(journal.events == ["start mixdown 10", "rest mixdown 10", "rest mixdown 10"])
    }

    @Test func `a muted app is waited for where the sound goes now`() throws {
        show(playing(on: headset))
        try keeper.setGain(0, for: "chrome")
        // A pause alone moves nothing, a new default output does.
        show(AppSound(processes: [chrome]))
        #expect(journal.events == ["start mixdown 20"])
        show(AppSound(processes: [chrome]), on: monitor)
        #expect(journal.events == ["start mixdown 20", "start stream 30", "stop mixdown 20"])
    }

    @Test func `muting a turned down app leaves no gap`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        try keeper.setGain(0, for: "chrome")
        try keeper.setGain(0.5, for: "chrome")
        #expect(journal.events == ["start mixdown 10"])
    }

    @Test func `new helper processes join the tap that is already running`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        show(playing(on: speakers, processes: [chrome, helper]))
        #expect(journal.events == ["start mixdown 10"])
        #expect(journal.alive.first?.processes == [chrome, helper])
    }

    @Test func `an app that quit leaves nothing behind, and finds its volume when it returns`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        show(nil)
        #expect(journal.alive.isEmpty)
        show(playing(on: speakers, processes: [helper]))
        #expect(journal.alive.map(\.gain) == [0.5])
    }

    @Test func `when macOS refuses, the app plays by itself and is not asked again and again`() throws {
        journal.refusal = AudioError(action: "нет", status: -1)
        show(playing(on: speakers))
        #expect(throws: AudioError.self) { try keeper.setGain(0.5, for: "chrome") }
        for _ in 0..<10 { show(playing(on: speakers)) }
        #expect(journal.attempts == 1)
        // The trouble is still reported while it lasts.
        #expect(throws: AudioError.self) { try keeper.setGain(0.5, for: "chrome") }
        #expect(journal.attempts == 1)
        journal.refusal = nil
        show(playing(on: headset), on: headset)
        #expect(journal.alive.map(\.kind) == [.mixdown(headset)])
    }

    @Test func `a failure on the new output does not leave the app silent on the old one`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        journal.refusal = AudioError(action: "нет", status: -1)
        show(playing(on: headset), on: headset)
        #expect(journal.alive.isEmpty)
    }

    @Test func `a device that changed its format gets a new tap, the others go on`() throws {
        show(playing(on: speakers, headset))
        try keeper.setGain(0.5, for: "chrome")
        journal.events = []
        keeper.rebuild(on: headset)
        #expect(journal.events == ["start stream 20", "stop stream 20"])
    }

    @Test func `after the sound server restarts everything is built from scratch`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        keeper.forget()
        #expect(journal.alive.isEmpty)
        show(playing(on: speakers, processes: [helper]))
        #expect(journal.alive.first?.processes == [helper])
        #expect(journal.alive.first?.gain == 0.5)
    }

    @Test func `letting everybody go also forgets the volumes`() throws {
        show(playing(on: speakers))
        try keeper.setGain(0.5, for: "chrome")
        keeper.releaseAll()
        show(playing(on: speakers))
        #expect(journal.alive.isEmpty)
    }
}

private extension TapKind {
    var name: String {
        switch self {
        case .mixdown(let output): "mixdown \(output.id)"
        case .stream(let output, _): "stream \(output.id)"
        }
    }
}

@Suite struct VolumeMemoryTests {
    @Test func `a microphone without a switch gets its own level back`() {
        var memory = VolumeMemory(volumes: [:])
        #expect(memory.level(for: "a", muting: true, current: 0.7) == 0)
        // A call app nudges the volume while the microphone is muted, and it is muted again.
        #expect(memory.level(for: "a", muting: true, current: 0.1) == 0)
        #expect(memory.level(for: "a", muting: false, current: 0) == 0.7)
        #expect(memory.volumes.isEmpty)
    }

    @Test func `a microphone that already stood at zero does not stay silent for good`() {
        var memory = VolumeMemory(volumes: [:])
        #expect(memory.level(for: "a", muting: true, current: 0) == 0)
        #expect(memory.level(for: "a", muting: false, current: 0) == 1)
        #expect(memory.level(for: "b", muting: false, current: 0.4) == 0.4)
    }
}
