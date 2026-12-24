import Foundation
@testable import RicassoCore
import RicassoStandIns
import Testing

@Suite struct MicrophoneTests {
    let system = StandInMicrophones()
    let clock = StandInClock()

    let razer = Microphone(id: "razer", name: "Razer Seiren", kind: .usb)
    let builtIn = Microphone(id: "mac", name: "MacBook Pro", kind: .builtIn)
    let pods = Microphone(id: "pods", name: "AirPods Max", kind: .headphones)

    init() {
        system.microphones = [razer, builtIn]
        system.currentID = "razer"
    }

    func keeper(main: Microphone? = nil, _ edit: (inout MicrophoneKeeper.Memory) -> Void = { _ in }, save: @escaping (MicrophoneKeeper.Memory) -> Void = { _ in }) -> MicrophoneKeeper {
        var memory = MicrophoneKeeper.Memory()
        memory.main = main.map { .init(id: $0.id, name: $0.name) }
        edit(&memory)
        return MicrophoneKeeper(system: system, memory: memory, now: { [clock] in clock.now }, save: save)
    }

    // MARK: The main microphone

    @Test func `AirPods do not take over the main microphone`() {
        let keeper = keeper(main: razer)
        system.connect(pods)
        #expect(system.currentID == "razer")
        #expect(keeper.current?.id == "razer")
        #expect(keeper.pickedID == nil)
    }

    @Test func `with no main microphone macOS decides`() {
        let keeper = keeper()
        system.connect(pods)
        #expect(keeper.current?.id == "pods")
        #expect(system.selections.isEmpty)
    }

    @Test func `with no main microphone an earlier choice does not stand in the way of AirPods`() {
        let keeper = keeper()
        clock.advance(by: 60)
        system.chooseElsewhere("mac")
        clock.advance(by: 3600)
        system.connect(pods)
        #expect(keeper.current?.id == "pods")
        #expect(system.selections.isEmpty)
    }

    @Test func `AirPods put on long after they were connected do not take over either`() {
        let keeper = keeper(main: razer)
        system.connect(pods, takingOver: false)
        clock.advance(by: 600)
        // The sound moves to the headset, and the microphone goes along.
        system.outputSwitch = OutputSwitch(name: pods.name, date: clock.now)
        system.chooseElsewhere("pods")
        #expect(system.currentID == "razer")
        #expect(keeper.pickedID == nil)
    }

    @Test func `AirPods chosen as the microphone by a person stay`() {
        let keeper = keeper(main: razer)
        system.connect(pods, takingOver: false)
        system.outputSwitch = OutputSwitch(name: pods.name, date: clock.now)
        clock.advance(by: 600)
        system.chooseElsewhere("pods")
        #expect(keeper.pickedID == "pods")
        #expect(system.currentID == "pods")
    }

    @Test func `while another account is in front, this one keeps its hands off the microphones`() {
        let keeper = keeper(main: razer)
        keeper.toggleMute()
        keeper.isAway = true
        // The person at the Mac unmutes and picks another microphone in their own account.
        system.muted = []
        system.chooseElsewhere("mac")
        for _ in 0..<5 { system.onChange() }
        #expect(system.muted.isEmpty)
        #expect(system.currentID == "mac")
        // Back in this account its own state is in force again, and the other choice is not taken for one made here.
        keeper.isAway = false
        #expect(system.muted == ["razer", "mac"])
        #expect(system.currentID == "razer")
        #expect(keeper.pickedID == nil)
    }

    @Test func `quitting from the background still gives the voice back`() {
        let keeper = keeper()
        keeper.toggleMute()
        keeper.isAway = true
        keeper.shutDown()
        #expect(system.muted.isEmpty)
    }

    @Test func `holding can be switched off`() {
        let keeper = keeper(main: razer) { $0.holdsMain = false }
        system.connect(pods)
        #expect(keeper.current?.id == "pods")
        keeper.setHoldsMain(true)
        #expect(system.currentID == "razer")
    }

    @Test func `a choice made in System Settings is respected`() {
        let keeper = keeper(main: razer)
        clock.advance(by: 60)
        system.chooseElsewhere("mac")
        #expect(keeper.current?.id == "mac")
        #expect(keeper.pickedID == "mac")
        #expect(system.selections.isEmpty)
    }

    @Test func `another microphone serves until it is unplugged, then the main one is back`() {
        let keeper = keeper(main: razer)
        system.connect(pods)
        keeper.pick("pods")
        #expect(system.currentID == "pods")
        // macOS falls back to the built-in one, which nobody asked for.
        system.disconnect("pods", fallingBackTo: "mac")
        #expect(system.currentID == "razer")
        #expect(keeper.pickedID == nil)
    }

    @Test func `the main microphone is taken again when it comes back`() {
        let keeper = keeper(main: razer)
        system.disconnect("razer", fallingBackTo: "mac")
        #expect(keeper.current?.id == "mac")
        #expect(keeper.main?.name == "Razer Seiren")
        system.connect(razer, takingOver: false)
        #expect(system.currentID == "razer")
    }

    @Test func `the choice of the main microphone is remembered and follows its new name`() {
        var saved = MicrophoneKeeper.Memory()
        let keeper = keeper(save: { saved = $0 })
        keeper.makeMain("mac")
        #expect(saved.main == .init(id: "mac", name: "MacBook Pro"))
        #expect(system.currentID == "mac")
        system.microphones[1].name = "Микрофон ноутбука"
        system.onChange()
        #expect(saved.main?.name == "Микрофон ноутбука")
        #expect(keeper.main?.name == "Микрофон ноутбука")
    }

    @Test func `the built-in microphone is not held while the lid is closed`() {
        system.currentID = "mac"
        let keeper = keeper(main: builtIn)
        system.isLidClosed = true
        system.connect(pods)
        #expect(keeper.current?.id == "pods")
        system.isLidClosed = false
        system.onChange()
        #expect(keeper.current?.id == "mac")
    }

    @Test func `an argument with another app ends in a pause, not in endless switching`() {
        let keeper = keeper(main: razer)
        system.connect(pods)
        for _ in 0..<10 {
            system.currentID = "pods"
            clock.advance(by: 0.5)
            system.onChange()
        }
        #expect(keeper.isResting)
        #expect(system.selections.count == MicrophoneKeeper.argumentLimit)
        #expect(keeper.current?.id == "pods")
        clock.advance(by: 301)
        system.onChange()
        #expect(keeper.current?.id == "razer")
    }

    @Test func `picking a microphone by hand ends the pause`() {
        let keeper = keeper(main: razer)
        system.connect(pods)
        for _ in 0..<10 { system.currentID = "pods"; system.onChange() }
        #expect(keeper.isResting)
        keeper.pick("razer")
        #expect(!keeper.isResting)
        #expect(system.currentID == "razer")
    }

    @Test func `a microphone that will not switch is explained`() {
        let keeper = keeper()
        system.selectError = StandInError("занят")
        keeper.pick("mac")
        #expect(keeper.problem?.contains("занят") == true)
        #expect(keeper.current?.id == "razer")
    }

    // MARK: Mute

    @Test func `one key mutes every microphone, not only the current one`() {
        let keeper = keeper()
        keeper.toggleMute()
        #expect(system.muted == ["razer", "mac"])
        #expect(keeper.title == "Микрофон выключен")
        keeper.toggleMute()
        #expect(system.muted.isEmpty)
        #expect(!keeper.isMuted)
    }

    @Test func `a microphone connected while muted is muted too`() {
        let keeper = keeper()
        keeper.toggleMute()
        system.connect(pods)
        #expect(system.muted.contains("pods"))
        keeper.toggleMute()
        #expect(system.muted.isEmpty)
    }

    @Test func `a microphone unplugged while muted is switched on when it comes back`() {
        let keeper = keeper()
        keeper.toggleMute()
        system.disconnect("razer", fallingBackTo: "mac")
        keeper.toggleMute()
        #expect(system.muted == ["razer"])
        system.connect(razer)
        #expect(system.muted.isEmpty)
    }

    @Test func `the key tells the truth when the microphone was muted elsewhere`() {
        system.muted = ["razer"]
        let keeper = keeper()
        #expect(keeper.isMuted)
        keeper.toggleMute()
        #expect(system.muted.isEmpty)
        #expect(!keeper.isMuted)
    }

    @Test func `a microphone someone else muted stays muted, unless it is the one in use`() {
        system.muted = ["mac"]
        let keeper = keeper()
        keeper.toggleMute()
        keeper.toggleMute()
        #expect(system.muted == ["mac"])
    }

    @Test func `a call that keeps switching the microphone on is named`() {
        system.stubborn = ["razer"]
        system.listeners = [Listener(name: "Safari", microphoneIDs: ["razer"])]
        let keeper = keeper()
        keeper.toggleMute()
        for _ in 0..<20 { system.onChange() }
        #expect(keeper.leaks == [.init(listener: "Safari", microphone: "Razer Seiren")])
        #expect(keeper.title == "Выключен, но Safari слышит")
        #expect(keeper.detail.hasPrefix("Через Razer Seiren."))
    }

    @Test func `the argument over mute ends in a pause, not in a hundred attempts`() {
        system.stubborn = ["razer"]
        let keeper = keeper()
        keeper.toggleMute()
        let before = system.muteAttempts
        for _ in 0..<600 {
            clock.advance(by: 1)
            system.onChange()
        }
        #expect(system.muteAttempts - before <= 2 * MicrophoneKeeper.argumentLimit + 2)
        #expect(keeper.isMuted)
    }

    @Test func `a microphone without a switch is reported only when someone listens to it`() {
        system.microphones.append(Microphone(id: "line", name: "Линейный вход", kind: .other, canMute: false))
        let keeper = keeper()
        keeper.toggleMute()
        #expect(keeper.leaks.isEmpty)
        system.listeners = [Listener(name: "Zoom", microphoneIDs: ["line"])]
        system.onChange()
        #expect(keeper.leaks == [.init(listener: "Zoom", microphone: "Линейный вход")])
    }

    @Test func `after a crash the microphones are still muted and one press brings them back`() {
        system.muted = ["razer", "mac"]
        let keeper = keeper { memory in
            memory.isMuted = true
            memory.mutedByUs = ["razer", "mac"]
        }
        #expect(keeper.isMuted)
        keeper.toggleMute()
        #expect(system.muted.isEmpty)
    }

    @Test func `a microphone that did not obey is not called muted`() {
        system.disobedient = ["razer"]
        let keeper = keeper()
        keeper.toggleMute()
        #expect(keeper.title == "Микрофон не выключился")
        #expect(keeper.detail.contains("не выключается"))
        #expect(keeper.disobedient != nil)
        // The next press that works clears it.
        system.disobedient = []
        keeper.toggleMute()
        keeper.toggleMute()
        #expect(keeper.title == "Микрофон выключен")
        #expect(keeper.disobedient == nil)
    }

    @Test func `quitting does not leave the user mute`() {
        let keeper = keeper()
        keeper.toggleMute()
        keeper.shutDown()
        #expect(system.muted.isEmpty)
    }

    // MARK: Words

    @Test func `the key says who is listening`() {
        let keeper = keeper()
        #expect(keeper.detail == "Сейчас никто не слушает.")
        system.listeners = [Listener(name: "Chrome", microphoneIDs: ["razer"])]
        system.onChange()
        #expect(keeper.detail == "Слушает Chrome.")
        system.listeners.append(Listener(name: "Zoom", microphoneIDs: ["razer"]))
        system.onChange()
        #expect(keeper.detail == "Слушают Chrome и Zoom.")
        system.listeners.append(Listener(name: "Echo", microphoneIDs: ["razer"]))
        system.onChange()
        #expect(keeper.detail == "Слушают Chrome и ещё 2.")
    }

    @Test func `with no microphone at all the key says so`() {
        system.microphones = []
        system.currentID = nil
        #expect(keeper().title == "Микрофона нет")
    }
}
