import Foundation
@testable import RicassoCore
import RicassoStandIns
import Testing

@Suite struct VersionTests {
    @Test func `versions are compared number by number`() throws {
        let sorted = try ["0.2.1", "0.3", "0.9.4", "0.10", "1.0.0.1"].map { try #require(Version($0)) }
        #expect(sorted == sorted.shuffled().sorted())
        #expect(Version("0.3") == Version("0.3.0"))
        #expect(Version("v0.3.1")?.description == "0.3.1")
    }

    @Test(arguments: ["", "v", "0.3.1-beta", "0..1", "1.2.3.4.5", "latest", "0.3.", "٣.١"])
    func `what is not a plain version is not offered to anybody`(text: String) {
        #expect(Version(text) == nil)
    }
}

@Suite struct UpdatesTests {
    let clock = StandInClock()
    let system = StandInUpdates()

    private func make(isOn: Bool = true, lastLook: Date? = nil) -> Updates {
        Updates(system: system, isOn: isOn, lastLook: lastLook, now: { [clock] in clock.now })
    }

    @Test func `a new version is fetched quietly, and one press installs it`() async {
        system.out = Version("0.3.1")
        let updates = make()
        var restarts = 0
        updates.onInstalled = { restarts += 1 }
        updates.lookIfDue()
        // Nobody has asked, so nothing moves on the screen meanwhile.
        #expect(updates.state == .quiet)
        await updates.settled()
        #expect(system.fetched == [Version("0.3.1")])
        #expect(updates.question == Version("0.3.1"))
        #expect(system.installed.isEmpty)
        updates.install()
        #expect(system.installed == [Version("0.3.1")])
        #expect(restarts == 1)
    }

    @Test(arguments: ["0.3.0", "0.2.9"])
    func `the same version and an older one are not news`(out: String) async {
        system.out = Version(out)
        let updates = make()
        updates.lookIfDue()
        await updates.settled()
        #expect(updates.state == .quiet)
        #expect(system.fetched.isEmpty)
    }

    @Test func `GitHub is asked once a day, however often the panel opens`() async {
        system.out = Version("0.3.0")
        let updates = make()
        for _ in 0..<5 {
            updates.lookIfDue()
            await updates.settled()
            clock.advance(by: 3600)
        }
        #expect(system.questions == 1)
        clock.advance(by: 86_400)
        updates.lookIfDue()
        await updates.settled()
        #expect(system.questions == 2)
    }

    @Test func `the day is remembered over a restart`() async {
        system.out = Version("0.3.0")
        var saved: Date?
        let updates = Updates(system: system, now: { [clock] in clock.now }, save: { saved = $0 })
        updates.lookIfDue()
        await updates.settled()
        clock.advance(by: 3600)
        make(lastLook: saved).lookIfDue()
        #expect(system.questions == 1)
    }

    @Test func `without a network it asks again in an hour and says nothing`() async {
        let updates = make()
        updates.lookIfDue()
        await updates.settled()
        #expect(updates.state == .quiet)
        clock.advance(by: 600)
        updates.lookIfDue()
        #expect(system.questions == 1)
        clock.advance(by: 3600)
        updates.lookIfDue()
        await updates.settled()
        #expect(system.questions == 2)
    }

    @Test func `a download that breaks off is tried again in an hour, not tomorrow`() async {
        system.out = Version("0.3.1")
        system.fetchError = StandInError("connection lost")
        let updates = make()
        updates.lookIfDue()
        await updates.settled()
        #expect(updates.state == .quiet)
        #expect(updates.lastLook == nil)
        system.fetchError = nil
        clock.advance(by: 3600)
        updates.lookIfDue()
        await updates.settled()
        #expect(updates.question == Version("0.3.1"))
    }

    private nonisolated struct NeedsNewerSystem: LocalizedError, Refusal {
        var errorDescription: String? { "needs macOS 99" }
    }

    /// Otherwise a Mac that stays on its macOS would fetch the same archive every day for years.
    @Test func `a version that is not for this Mac is fetched once, and the settings say why it is not here`() async {
        system.out = Version("0.3.1")
        system.fetchError = NeedsNewerSystem()
        let updates = make()
        for _ in 0..<3 {
            updates.lookIfDue()
            await updates.settled()
            #expect(updates.state == .failed("needs macOS 99"))
            #expect(updates.question == nil)
            clock.advance(by: 90_000)
        }
        #expect(system.questions == 3)
        #expect(system.fetched.count == 1)
        // By hand it is tried again, and so is the version after it.
        updates.look()
        await updates.settled()
        #expect(system.fetched.count == 2)
        system.out = Version("0.3.2")
        system.fetchError = nil
        updates.lookIfDue()
        clock.advance(by: 90_000)
        updates.lookIfDue()
        await updates.settled()
        #expect(updates.question == Version("0.3.2"))
    }

    @Test func `whoever presses the button hears that there is no answer`() async {
        let updates = make()
        updates.look()
        #expect(updates.state == .looking)
        await updates.settled()
        guard case .failed = updates.state else { return #expect(Bool(false), "\(updates.state)") }
        // And a good answer later takes the bad one back.
        system.out = Version("0.3.0")
        updates.look()
        await updates.settled()
        #expect(updates.state == .quiet)
    }

    @Test func `switched off, Ricasso does not go to the network by itself`() async {
        system.out = Version("0.3.1")
        let updates = make(isOn: false)
        updates.lookIfDue()
        #expect(system.questions == 0)
        updates.look()
        await updates.settled()
        #expect(updates.state == .ready(Version("0.3.1")!))
        // The answer is in the settings, where the question was. The panel does not bring it up.
        #expect(updates.question == nil)
    }

    /// Quitting gives the microphone back. In the middle of a call that would be heard.
    @Test(arguments: [Updates.Hold.microphone, .sleep, .sound, .files])
    func `while something is held, an update neither asks nor restarts`(hold: Updates.Hold) async {
        system.out = Version("0.3.1")
        let updates = make()
        var held: Updates.Hold? = hold
        updates.hold = { held }
        updates.lookIfDue()
        await updates.settled()
        #expect(updates.question == nil)
        updates.install()
        #expect(system.installed.isEmpty)
        #expect(updates.state == .ready(Version("0.3.1")!))
        held = nil
        #expect(updates.question == Version("0.3.1"))
    }

    @Test func `put off, the question comes back only with a newer version`() async {
        system.out = Version("0.3.1")
        let updates = make()
        updates.lookIfDue()
        await updates.settled()
        updates.putOff()
        #expect(updates.question == nil)
        clock.advance(by: 90_000)
        updates.lookIfDue()
        await updates.settled()
        #expect(updates.question == nil)
        system.out = Version("0.4")
        clock.advance(by: 90_000)
        updates.lookIfDue()
        await updates.settled()
        #expect(updates.question == Version("0.4"))
    }

    @Test func `what was fetched before the Mac was restarted is offered at once, and not fetched again`() async {
        system.waiting = Version("0.3.1")
        system.out = Version("0.3.1")
        let updates = make()
        #expect(updates.question == Version("0.3.1"))
        updates.lookIfDue()
        await updates.settled()
        #expect(system.fetched.isEmpty)
        #expect(updates.question == Version("0.3.1"))
    }

    @Test func `an app that cannot replace itself leaves GitHub alone and tells only who asks`() async {
        system.out = Version("0.3.1")
        system.canReplaceItself = false
        let updates = make()
        updates.lookIfDue()
        #expect(system.questions == 0)
        updates.look()
        await updates.settled()
        #expect(updates.state == .byHand(Version("0.3.1")!))
        #expect(system.fetched.isEmpty)
        #expect(updates.question == nil)
    }

    @Test func `an installation that fails is told, and the app goes on`() async {
        system.waiting = Version("0.3.1")
        system.installError = StandInError("нет места")
        let updates = make()
        var restarts = 0
        updates.onInstalled = { restarts += 1 }
        updates.install()
        #expect(updates.state == .failed("нет места"))
        #expect(restarts == 0)
    }

    @Test func `a clock that was set back does not stop the updates for good`() async {
        system.out = Version("0.3.0")
        let updates = make(lastLook: clock.now + 400 * 86_400)
        updates.lookIfDue()
        await updates.settled()
        #expect(system.questions == 1)
    }
}
