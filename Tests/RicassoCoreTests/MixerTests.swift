import Foundation
import RicassoCore
import RicassoStandIns
import Testing

@Suite struct MixerTests {
    let sound = StandInSound()
    let clock = StandInClock()

    init() {
        sound.outputs = [SoundDevice(id: "display", name: "Studio Display", kind: .display), SoundDevice(id: "pods", name: "AirPods", kind: .headphones)]
        sound.currentOutputID = "display"
        play("chrome", "spotify")
    }

    func play(_ ids: String...) {
        sound.apps = ids.map { SoundingApp(id: $0, name: $0.capitalized, isPlaying: true) }
        sound.onChange()
    }

    func quiet(_ id: String) {
        sound.apps = sound.apps.map { SoundingApp(id: $0.id, name: $0.name, isPlaying: $0.id == id ? false : $0.isPlaying) }
        sound.onChange()
    }

    func mixer(_ settings: [String: Mixer.Setting] = [:], save: @escaping ([String: Mixer.Setting]) -> Void = { _ in }) -> Mixer {
        Mixer(system: sound, settings: settings, now: { [clock] in clock.now }, save: save)
    }

    @Test func `every playing app gets a fader, untouched apps are not passed through`() {
        let mixer = mixer()
        #expect(mixer.channels.map(\.id) == ["chrome", "spotify"])
        #expect(mixer.channels.allSatisfy { $0.volume == 1 && !$0.isMuted })
        #expect(sound.gains.isEmpty)
    }

    @Test func `half of the fader is about half as loud`() {
        let mixer = mixer()
        mixer.setVolume(0.5, for: "chrome")
        #expect(sound.gains["chrome"] == 0.25)
        #expect(Mixer.gain(0) == 0)
        #expect(Mixer.gain(1) == 1)
    }

    @Test func `the fader does not leave its slot`() {
        let mixer = mixer()
        mixer.setVolume(1.7, for: "chrome")
        #expect(mixer.channels[0].volume == 1)
        mixer.setVolume(-0.3, for: "chrome")
        #expect(mixer.channels[0].volume == 0)
    }

    @Test func `mute keeps the place of the fader, moving the fader ends the mute`() {
        let mixer = mixer()
        mixer.setVolume(0.8, for: "chrome")
        mixer.toggleMute("chrome")
        #expect(sound.gains["chrome"] == 0)
        #expect(mixer.channels[0].volume == 0.8)
        mixer.setVolume(0.6, for: "chrome")
        #expect(!mixer.channels[0].isMuted)
        #expect(sound.gains["chrome"] == Mixer.gain(0.6))
    }

    @Test func `volumes are remembered, untouched ones are not written down`() {
        var saved: [String: Mixer.Setting] = [:]
        let mixer = mixer { saved = $0 }
        mixer.setVolume(0.4, for: "spotify")
        #expect(saved == ["spotify": .init(volume: 0.4)])
        mixer.setVolume(1, for: "spotify")
        #expect(saved.isEmpty)
        #expect(sound.gains["spotify"] == nil)
    }

    @Test func `a remembered volume applies as soon as the app plays`() {
        sound.apps = []
        let mixer = mixer(["telegram": .init(volume: 0.5)])
        #expect(mixer.channels.isEmpty)
        play("telegram")
        #expect(sound.gains["telegram"] == 0.25)
    }

    @Test func `faders keep their places when apps come and go`() {
        let mixer = mixer()
        play("spotify", "arc", "chrome")
        #expect(mixer.channels.map(\.id) == ["chrome", "spotify", "arc"])
    }

    @Test func `a pause between songs does not take the fader away, a long silence does`() {
        let mixer = mixer()
        quiet("spotify")
        clock.advance(by: 299)
        mixer.refresh()
        #expect(mixer.channels.map(\.id) == ["chrome", "spotify"])
        clock.advance(by: 2)
        mixer.refresh()
        #expect(mixer.channels.map(\.id) == ["chrome"])
    }

    @Test func `an app that was turned down stays in sight while it is quiet`() {
        let mixer = mixer()
        mixer.setVolume(0.2, for: "spotify")
        quiet("spotify")
        clock.advance(by: 3600)
        mixer.refresh()
        #expect(mixer.channels.contains { $0.id == "spotify" })
    }

    // MARK: Permission

    @Test func `without the permission the fader asks for it and stays where it was`() async {
        sound.capturePermission = .notAsked
        let mixer = mixer()
        mixer.setVolume(0.3, for: "chrome")
        #expect(mixer.needsPermission)
        #expect(mixer.channels[0].volume == 1)
        #expect(sound.gains.isEmpty)
        await mixer.allowCapture()
        #expect(!mixer.needsPermission)
        mixer.setVolume(0.3, for: "chrome")
        #expect(sound.gains["chrome"] == Mixer.gain(0.3))
    }

    @Test func `a refusal leaves the explanation in place`() async {
        sound.capturePermission = .notAsked
        sound.permissionAnswer = .denied
        let mixer = mixer()
        mixer.toggleMute("chrome")
        await mixer.allowCapture()
        #expect(mixer.permission == .denied)
        #expect(mixer.needsPermission)
    }

    @Test func `volumes set earlier wait for the permission instead of silencing the app`() async {
        sound.capturePermission = .notAsked
        let mixer = mixer(["chrome": .init(volume: 0.5)])
        #expect(sound.gains.isEmpty)
        await mixer.allowCapture()
        #expect(sound.gains["chrome"] == 0.25)
    }

    // MARK: Output

    @Test func `the output follows the choice, here or in Control Center`() {
        let mixer = mixer()
        mixer.chooseOutput("pods")
        #expect(mixer.output?.name == "AirPods")
        sound.currentOutputID = "display"
        sound.onChange()
        #expect(mixer.output?.name == "Studio Display")
    }

    @Test func `a monitor with its own knob has no fader to move`() {
        sound.outputVolume = nil
        let mixer = mixer()
        #expect(mixer.outputVolume == nil)
        mixer.setOutputVolume(0.4)
        #expect(sound.outputVolume == nil)
    }

    @Test func `turning the output up ends its mute`() {
        sound.isOutputMuted = true
        let mixer = mixer()
        mixer.setOutputVolume(0.4)
        #expect(!mixer.isOutputMuted)
        #expect(mixer.outputVolume == 0.4)
    }

    @Test func `a device that disappeared is explained, not ignored`() {
        let mixer = mixer()
        sound.error = StandInError("устройство отключено")
        mixer.chooseOutput("pods")
        #expect(mixer.problem == "устройство отключено")
        #expect(mixer.output?.id == "display")
    }

    @Test func `quitting gives every app its own sound back, and nothing takes it again`() {
        let mixer = mixer()
        mixer.toggleMute("chrome")
        mixer.shutDown()
        #expect(sound.isReleased)
        #expect(sound.gains.isEmpty)
        sound.onChange()
        #expect(sound.gains.isEmpty)
    }

    // MARK: What macOS does not announce

    @Test func `opening the panel shows what plays now, even if macOS kept quiet about it`() {
        let mixer = mixer()
        sound.unannounced = [SoundingApp(id: "telegram", name: "Telegram", isPlaying: true)]
        mixer.refresh()
        #expect(!mixer.channels.contains { $0.id == "telegram" })
        mixer.look()
        #expect(mixer.channels.contains { $0.id == "telegram" })
    }

    @Test func `after waking up the volumes are put to work again`() {
        let mixer = mixer()
        mixer.setVolume(0.5, for: "chrome")
        mixer.restart()
        #expect(sound.restarts == 1)
        #expect(sound.gains["chrome"] == 0.25)
    }

    @Test func `a permission withdrawn in System Settings makes the apps loud, not silent, and the faders say so`() {
        let mixer = mixer()
        mixer.toggleMute("chrome")
        sound.capturePermission = .denied
        mixer.refresh()
        #expect(sound.gains.isEmpty)
        #expect(mixer.channels.allSatisfy { !$0.isMuted && $0.volume == 1 })
        sound.capturePermission = .granted
        mixer.refresh()
        #expect(mixer.channels.first { $0.id == "chrome" }?.isMuted == true)
        #expect(sound.gains["chrome"] == 0)
    }

    @Test func `a trouble with an app leaves the panel when it is over`() {
        let mixer = mixer()
        sound.error = StandInError("занято")
        mixer.setVolume(0.5, for: "chrome")
        #expect(mixer.problem == "Chrome: занято")
        sound.error = nil
        mixer.refresh()
        #expect(mixer.problem == nil)
    }
}
