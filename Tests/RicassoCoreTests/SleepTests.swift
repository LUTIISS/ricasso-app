import Foundation
import RicassoCore
import RicassoStandIns
import Testing

@Suite struct SleepTests {
    let power = StandInPower()
    let clock = StandInClock()

    func keeper(displayOn: Bool = false, floor: Int = 15) -> SleepKeeper {
        SleepKeeper(power: power, scheduler: clock, keepsDisplayOn: displayOn, batteryFloor: floor)
    }

    // MARK: Three positions

    @Test func `the Mac sleeps as usual until asked otherwise`() async {
        let sleep = keeper()
        await sleep.settled()
        #expect(sleep.mode == .asUsual)
        #expect(power.held == nil)
        #expect(power.switchLog.isEmpty)
    }

    @Test func `awake holds idle sleep and leaves the display and the lid alone`() async {
        let sleep = keeper()
        sleep.choose(.awake)
        await sleep.settled()
        #expect(power.held?.keepsDisplayOn == false)
        #expect(power.switchLog.isEmpty)
    }

    @Test func `the display can be kept on in the middle of a session`() async {
        let sleep = keeper()
        sleep.choose(.awake)
        await sleep.settled()
        sleep.keepsDisplayOn = true
        await sleep.settled()
        #expect(power.held?.keepsDisplayOn == true)
        sleep.choose(.asUsual)
        await sleep.settled()
        #expect(power.held == nil)
    }

    @Test func `with the lid covered the system switch goes on and comes back`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        #expect(power.isSleepDisabled)
        sleep.choose(.asUsual)
        await sleep.settled()
        #expect(power.switchLog == [true, false])
        #expect(power.held == nil)
    }

    @Test func `going from a covered lid to plain awake gives the lid back`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        sleep.choose(.awake)
        await sleep.settled()
        #expect(!power.isSleepDisabled)
        #expect(power.held?.keepsDisplayOn == false)
    }

    @Test func `quick clicks end in the last choice`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        // The switch is still on its way when the user changes their mind.
        power.duringSwitch = { [power] in
            power.duringSwitch = {}
            sleep.choose(.asUsual)
        }
        await sleep.settled()
        #expect(sleep.mode == .asUsual)
        #expect(power.switchLog == [true, false])
        #expect(!power.isSleepDisabled)
    }

    // MARK: Over an update

    /// What the old version writes down, and the new one reads.
    func handOver(_ sleep: SleepKeeper) async throws -> SleepSession {
        let left = try JSONEncoder().encode(#require(sleep.session))
        await sleep.shutDown()
        return try JSONDecoder().decode(SleepSession.self, from: left)
    }

    @Test(arguments: [SleepMode.awake, .awakeLidClosed])
    func `an update does not end the wakefulness, and it still ends when it was going to`(mode: SleepMode) async throws {
        let old = keeper()
        old.choose(mode)
        old.choose(.hour)
        await old.settled()
        clock.advance(by: 1800)
        let session = try await handOver(old)
        // In between everything was given back: if the new version does not start, the Mac sleeps as usual.
        #expect(power.held == nil)
        #expect(!power.isSleepDisabled)

        clock.advance(by: 2)
        let new = keeper()
        new.resume(session) { _ in true }
        await new.settled()
        #expect(new.mode == mode)
        #expect(new.limit == session.limit)
        #expect(power.held != nil)
        #expect(power.isSleepDisabled == (mode == .awakeLidClosed))
        clock.advance(by: 1800)
        await new.settled()
        #expect(new.ending == .timeUp)
        #expect(power.held == nil)
    }

    @Test func `an app that closes during the update ends the wakefulness, and that is told`() async throws {
        let old = keeper()
        old.choose(.awakeLidClosed)
        old.choose(limit: .app(AppReference(bundleID: "build", name: "Xcode")))
        await old.settled()
        let session = try await handOver(old)
        let new = keeper()
        var told: SleepEnding?
        new.onEnding = { told = $0 }
        new.resume(session) { _ in false }
        await new.settled()
        #expect(told == .appClosed("Xcode"))
        #expect(!new.isActive)
        #expect(!power.isSleepDisabled)
    }

    @Test func `whoever comes back an hour later finds a Mac that sleeps as usual`() async throws {
        let old = keeper()
        old.choose(.awakeLidClosed)
        await old.settled()
        let session = try await handOver(old)
        clock.advance(by: 3600)
        let new = keeper()
        new.resume(session) { _ in true }
        await new.settled()
        #expect(!new.isActive)
        #expect(!power.isSleepDisabled)
    }

    @Test func `with nothing to keep awake there is nothing to hand over`() async {
        let sleep = keeper()
        #expect(sleep.session == nil)
        #expect(sleep.canPause)
    }

    /// Shut away the Mac would be asleep before the new version is there. On external displays it stays awake by itself.
    @Test func `a Mac that works with its lid closed is not left alone for a second`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        #expect(sleep.canPause)
        power.isLidClosed = true
        #expect(sleep.canPause)
        power.isShutAway = true
        #expect(!sleep.canPause)
        sleep.choose(.asUsual)
        await sleep.settled()
        #expect(sleep.canPause)
    }

    @Test func `an update here does not take the lid away from the other account`() async throws {
        let mac = StandInMac()
        let (mine, theirs) = (StandInPower(mac: mac), StandInPower(mac: mac))
        let other = SleepKeeper(power: theirs, scheduler: clock)
        other.choose(.awakeLidClosed)
        await other.settled()
        let old = SleepKeeper(power: mine, scheduler: clock)
        old.choose(.awakeLidClosed)
        await old.settled()
        let session = try await handOver(old)
        #expect(mac.isSleepDisabled)
        let new = SleepKeeper(power: mine, scheduler: clock)
        new.resume(session) { _ in true }
        await new.settled()
        #expect(new.mode == .awakeLidClosed)
        new.choose(.asUsual)
        await new.settled()
        other.refresh()
        await other.settled()
        #expect(other.mode == .awakeLidClosed)
        #expect(mac.isSleepDisabled)
    }

    // MARK: Consent

    @Test func `without the administrator's consent nothing is switched and the reason is shown`() async {
        power.canDisableSleep = false
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        #expect(sleep.mode == .asUsual)
        #expect(sleep.problem == .needsPermission)
        #expect(power.switchLog.isEmpty)
    }

    @Test func `the password turns the mode on at once`() async {
        power.canDisableSleep = false
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.giveConsent()
        await sleep.settled()
        #expect(sleep.mode == .awakeLidClosed)
        #expect(sleep.problem == nil)
        #expect(power.isSleepDisabled)
    }

    @Test func `closing the password dialog changes nothing and blames nobody`() async {
        power.canDisableSleep = false
        power.permissionAnswer = .failure(CancellationError())
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.giveConsent()
        #expect(sleep.mode == .asUsual)
        #expect(sleep.problem == nil)
    }

    @Test func `when macOS refuses, the panel does not pretend that the lid is covered`() async {
        power.switchError = StandInError("нет")
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        #expect(sleep.mode == .awake)
        #expect(sleep.problem == .failed("нет"))
        #expect(power.held?.keepsDisplayOn == false)
    }

    @Test func `a withdrawn consent is asked for again`() async {
        let sleep = keeper()
        power.switchError = StandInError("a password is required")
        power.duringSwitch = { [power] in power.canDisableSleep = false }
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        #expect(sleep.problem == .needsPermission)
    }

    // MARK: Limits

    @Test func `time runs out and sleep comes back with an explanation`() async {
        var heard: [SleepEnding] = []
        let sleep = keeper()
        sleep.onEnding = { heard.append($0) }
        sleep.choose(.awakeLidClosed)
        sleep.choose(.hour)
        await sleep.settled()
        clock.advance(by: 3599)
        #expect(sleep.mode == .awakeLidClosed)
        clock.advance(by: 1)
        await sleep.settled()
        #expect(sleep.mode == .asUsual)
        #expect(heard == [.timeUp])
        #expect(!power.isSleepDisabled)
        #expect(sleep.wording.detail == "Время вышло, сон вернулся.")
    }

    @Test func `a timer that was slept through ends the session after waking up`() async {
        let sleep = keeper()
        sleep.choose(.awake)
        sleep.choose(.hour)
        clock.advance(by: 9 * 3600, firing: false)
        #expect(sleep.mode == .awake)
        sleep.refresh()
        #expect(sleep.mode == .asUsual)
        #expect(sleep.ending == .timeUp)
    }

    @Test func `another mode keeps the time that was chosen`() async {
        let sleep = keeper()
        sleep.choose(.awake)
        sleep.choose(.twoHours)
        let limit = sleep.limit
        sleep.choose(.awakeLidClosed)
        #expect(sleep.limit == limit)
    }

    @Test func `the timer of an old session does not end the new one`() async {
        let sleep = keeper()
        sleep.choose(.awake)
        sleep.choose(.halfAnHour)
        sleep.choose(.asUsual)
        sleep.choose(.awake)
        #expect(sleep.limit == .none)
        clock.advance(by: 3600)
        #expect(sleep.mode == .awake)
    }

    @Test func `the session lives as long as the chosen app`() async {
        let sleep = keeper()
        sleep.choose(.awake)
        sleep.choose(limit: .app(AppReference(bundleID: "render", name: "Final Cut Pro")))
        sleep.appClosed(bundleID: "browser")
        #expect(sleep.mode == .awake)
        sleep.appClosed(bundleID: "render")
        #expect(sleep.mode == .asUsual)
        #expect(sleep.ending == .appClosed("Final Cut Pro"))
    }

    @Test func `morning is the next eight o'clock, today or tomorrow`() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Warsaw"))
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
        }
        #expect(SleepDuration.untilMorning.end(from: date(23, 23), calendar: calendar) == date(24, 8))
        #expect(SleepDuration.untilMorning.end(from: date(24, 1), calendar: calendar) == date(24, 8))
        #expect(SleepDuration.untilMorning.end(from: date(24, 8), calendar: calendar) == date(25, 8))
        // The night the clocks go back is an hour longer, and eight is still eight.
        #expect(SleepDuration.untilMorning.end(from: date(24, 23, month: 10), calendar: calendar) == date(25, 8, month: 10))
    }

    // MARK: Safety

    @Test func `on battery the session ends at the floor`() async {
        let sleep = keeper(floor: 20)
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        sleep.batteryChanged(Battery(level: 21, isDischarging: true))
        #expect(sleep.isActive)
        sleep.batteryChanged(Battery(level: 20, isDischarging: true))
        await sleep.settled()
        #expect(sleep.ending == .batteryLow(20))
        #expect(!power.isSleepDisabled)
    }

    @Test func `a low charge does not matter while the Mac is plugged in`() async {
        let sleep = keeper(floor: 20)
        sleep.choose(.awake)
        sleep.batteryChanged(Battery(level: 5, isDischarging: false))
        #expect(sleep.isActive)
    }

    @Test func `below the floor the mode does not start and says why`() async {
        let sleep = keeper(floor: 15)
        sleep.batteryChanged(Battery(level: 9, isDischarging: true))
        sleep.choose(.awake)
        #expect(!sleep.isActive)
        #expect(sleep.problem == .batteryBelowFloor(level: 9, floor: 15))
    }

    @Test func `a Mac that gets hot in a bag goes to sleep`() async {
        let sleep = keeper()
        sleep.batteryChanged(Battery(level: 90, isDischarging: true))
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        sleep.heatChanged(.hot)
        #expect(sleep.isActive)
        // The heat was announced before the lid was closed. macOS will not announce it again.
        power.isLidClosed = true
        sleep.refresh()
        await sleep.settled()
        #expect(sleep.ending == .tooHot)
        #expect(!power.isSleepDisabled)
    }

    @Test func `on the desk with power a hot Mac goes on working, an overheated one does not`() async {
        let sleep = keeper()
        power.isLidClosed = true
        sleep.batteryChanged(Battery(level: 90, isDischarging: false))
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        sleep.heatChanged(.hot)
        #expect(sleep.isActive)
        sleep.heatChanged(.dangerous)
        #expect(sleep.ending == .tooHot)
    }

    @Test func `with the lid open heat is none of our business`() {
        let sleep = keeper()
        sleep.choose(.awake)
        sleep.heatChanged(.dangerous)
        #expect(sleep.isActive)
    }

    @Test func `an overheated Mac is not covered in the first place`() {
        let sleep = keeper()
        sleep.heatChanged(.dangerous)
        sleep.choose(.awakeLidClosed)
        #expect(!sleep.isActive)
        #expect(sleep.problem == .tooHot)
        sleep.heatChanged(.normal)
        #expect(sleep.problem == nil)
    }

    @Test func `the refusal over a low battery is gone once the Mac is plugged in`() {
        let sleep = keeper(floor: 15)
        sleep.batteryChanged(Battery(level: 9, isDischarging: true))
        sleep.choose(.awake)
        #expect(sleep.problem?.words.contains("Заряд 9 %") == true)
        sleep.batteryChanged(Battery(level: 9, isDischarging: false))
        #expect(sleep.problem == nil)
    }

    @Test func `a clock that was set back does not make the session endless`() async {
        let sleep = keeper()
        sleep.choose(.awake)
        sleep.choose(.hour)
        clock.setBack(by: 1800)
        #expect(sleep.isActive)
        clock.advance(by: 5400)
        #expect(sleep.ending == .timeUp)
    }

    @Test func `a Mac shut in a bag falls asleep right when the session ends`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        sleep.choose(.hour)
        await sleep.settled()
        power.isShutAway = true
        clock.advance(by: 3600)
        await sleep.settled()
        #expect(power.sleepNowCount == 1)
    }

    @Test func `a Mac in front of its owner is not put to sleep when the session ends`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        sleep.choose(.asUsual)
        await sleep.settled()
        #expect(power.sleepNowCount == 0)
    }

    @Test func `quitting gives sleep back without putting the Mac to sleep`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        power.isShutAway = true
        await sleep.shutDown()
        #expect(!power.isSleepDisabled)
        #expect(power.held == nil)
        #expect(power.sleepNowCount == 0)
    }

    // MARK: Someone else at the switch

    @Test func `sleep switched off from Terminal is noticed and left alone`() async {
        power.isSleepDisabled = true
        let sleep = keeper()
        await sleep.settled()
        #expect(sleep.isDisabledElsewhere)
        #expect(sleep.mode == .asUsual)
        #expect(sleep.wording.title == "Сон выключен не здесь")
        #expect(power.switchLog.isEmpty)
    }

    @Test func `choosing "as usual" gives back the sleep that someone else took`() async {
        power.isSleepDisabled = true
        let sleep = keeper()
        sleep.choose(.asUsual)
        await sleep.settled()
        #expect(!power.isSleepDisabled)
        #expect(!sleep.isDisabledElsewhere)
        #expect(sleep.wording.title == "Спит как обычно")
    }

    @Test func `while someone else keeps sleep off, any choice needs the password first`() async {
        power.isSleepDisabled = true
        power.canDisableSleep = false
        let sleep = keeper()
        for mode in SleepMode.allCases {
            sleep.choose(mode)
            #expect(sleep.problem == .needsPermission)
            #expect(sleep.isDisabledElsewhere)
        }
        // The password carries out the last choice, not just any.
        sleep.choose(.awake)
        await sleep.giveConsent()
        await sleep.settled()
        #expect(sleep.mode == .awake)
        #expect(!power.isSleepDisabled)
        #expect(power.held?.keepsDisplayOn == false)
    }

    @Test func `plain "awake" lets a closed lid put the Mac to sleep even after a foreign switch`() async {
        power.isSleepDisabled = true
        let sleep = keeper()
        sleep.choose(.awake)
        await sleep.settled()
        #expect(!power.isSleepDisabled)
        #expect(sleep.wording.detail == "Пока крышка открыта.")
    }

    @Test func `choosing the covered lid takes the foreign switch over and returns it at the end`() async {
        power.isSleepDisabled = true
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        #expect(!sleep.isDisabledElsewhere)
        sleep.choose(.asUsual)
        await sleep.settled()
        #expect(!power.isSleepDisabled)
    }

    @Test func `a switch left on by a crash goes back at the next launch`() async {
        power.isSleepDisabled = true
        power.isSwitchLeftByUs = true
        let sleep = keeper()
        await sleep.settled()
        #expect(!power.isSleepDisabled)
        #expect(!sleep.isDisabledElsewhere)
    }

    @Test func `when somebody gives sleep back in Terminal, the session ends and says so`() async {
        var heard: [SleepEnding] = []
        let sleep = keeper()
        sleep.onEnding = { heard.append($0) }
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        power.isSleepDisabled = false
        clock.advance(by: 60)
        await sleep.settled()
        #expect(sleep.mode == .asUsual)
        #expect(!power.isSleepDisabled)
        #expect(power.switchLog == [true])
        #expect(heard == [.returnedElsewhere])
        #expect(sleep.wording.detail == "Сон вернули в другом месте.")
    }

    // MARK: When macOS does not obey

    @Test func `sleep that could not be given back is tried again until it is`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        power.switchError = StandInError("занято")
        sleep.choose(.asUsual)
        await sleep.settled()
        #expect(sleep.isReturning)
        #expect(sleep.isMacAwake)
        #expect(sleep.wording.title == "Сон ещё не вернулся")
        for _ in 0..<3 {
            clock.advance(by: 60)
            await sleep.settled()
        }
        #expect(power.isSleepDisabled)
        power.switchError = nil
        clock.advance(by: 60)
        await sleep.settled()
        #expect(!power.isSleepDisabled)
        #expect(!sleep.isReturning)
        #expect(sleep.problem == nil)
        #expect(sleep.wording.title == "Спит как обычно")
    }

    @Test func `the first retry comes within seconds, a stubborn Mac is not pestered`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        var attempts = 0
        power.switchError = StandInError("занято")
        power.duringSwitch = { attempts += 1 }
        sleep.choose(.asUsual)
        await sleep.settled()
        clock.advance(by: 5)
        await sleep.settled()
        #expect(attempts == 2)
        for _ in 0..<600 {
            clock.advance(by: 1)
            await sleep.settled()
        }
        #expect((10...13).contains(attempts))
    }

    @Test func `the end of a session is announced only when sleep really is back`() async {
        var heard: [SleepEnding] = []
        let sleep = keeper()
        sleep.onEnding = { heard.append($0) }
        sleep.choose(.awakeLidClosed)
        sleep.choose(.hour)
        await sleep.settled()
        power.switchError = StandInError("занято")
        clock.advance(by: 3600)
        await sleep.settled()
        #expect(heard.isEmpty)
        #expect(sleep.wording.title == "Сон ещё не вернулся")
        power.switchError = nil
        clock.advance(by: 5)
        await sleep.settled()
        #expect(heard == [.timeUp])
        #expect(sleep.wording.detail == "Время вышло, сон вернулся.")
    }

    @Test func `when the consent is gone at the end, the password gives sleep back and does not start a new session`() async {
        let sleep = keeper()
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        power.switchError = StandInError("a password is required")
        power.duringSwitch = { [power] in power.canDisableSleep = false }
        sleep.choose(.asUsual)
        await sleep.settled()
        #expect(sleep.problem == .needsPermission)
        power.switchError = nil
        power.duringSwitch = {}
        await sleep.giveConsent()
        await sleep.settled()
        #expect(sleep.mode == .asUsual)
        #expect(!power.isSleepDisabled)
    }

    @Test func `while the switch is slow, nobody is told that the lid may be closed`() async {
        let sleep = keeper()
        var words = ""
        power.duringSwitch = { [clock] in
            clock.advance(by: 2)
            words = sleep.wording.detail
        }
        sleep.choose(.awakeLidClosed)
        await sleep.settled()
        #expect(words == "macOS ещё переключает сон. Крышку пока не закрывай.")
        #expect(sleep.wording.detail == "Крышку можно закрыть.")
    }

    @Test func `a session that could not start does not leave its time to the next one`() async {
        let sleep = keeper()
        power.holdError = StandInError("нет")
        sleep.choose(.awake)
        sleep.choose(.hour)
        await sleep.settled()
        #expect(sleep.mode == .asUsual)
        #expect(sleep.limit == .none)
    }

    // MARK: Two accounts of one Mac

    @Test func `the session of another account outlives ours, and the last one gives sleep back`() async {
        let mac = StandInMac()
        let (here, there) = (StandInPower(mac: mac), StandInPower(mac: mac))
        let first = SleepKeeper(power: here, scheduler: clock)
        let second = SleepKeeper(power: there, scheduler: clock)
        first.choose(.awakeLidClosed)
        await first.settled()
        second.refresh()
        #expect(second.isDisabledElsewhere)
        second.choose(.awakeLidClosed)
        second.choose(.hour)
        await second.settled()

        there.isShutAway = true
        clock.advance(by: 3600)
        await second.settled()
        await first.settled()
        #expect(second.mode == .asUsual)
        #expect(mac.isSleepDisabled)
        #expect(there.sleepNowCount == 0)
        #expect(first.mode == .awakeLidClosed)

        first.choose(.asUsual)
        await first.settled()
        #expect(!mac.isSleepDisabled)
    }

    @Test func `quitting in one account does not end the session in the other`() async {
        let mac = StandInMac()
        let (here, there) = (StandInPower(mac: mac), StandInPower(mac: mac))
        let first = SleepKeeper(power: here, scheduler: clock)
        first.choose(.awakeLidClosed)
        await first.settled()
        let second = SleepKeeper(power: there, scheduler: clock)
        second.choose(.awakeLidClosed)
        await second.settled()
        await second.shutDown()
        #expect(mac.isSleepDisabled)
        #expect(there.hasLeftSwitch)
    }

    @Test func `a person who wants sleep back gets it, and the other account learns about it`() async {
        let mac = StandInMac()
        let (here, there) = (StandInPower(mac: mac), StandInPower(mac: mac))
        let first = SleepKeeper(power: here, scheduler: clock)
        let second = SleepKeeper(power: there, scheduler: clock)
        first.choose(.awakeLidClosed)
        await first.settled()
        second.refresh()
        second.choose(.asUsual)
        await second.settled()
        #expect(!mac.isSleepDisabled)
        clock.advance(by: 60)
        await first.settled()
        // Not switched on again behind the person's back.
        #expect(!mac.isSleepDisabled)
        #expect(first.ending == .returnedElsewhere)
    }

    @Test func `an old note about a crash does not end what another account has started since`() async {
        let mac = StandInMac()
        let (here, there) = (StandInPower(mac: mac), StandInPower(mac: mac))
        let first = SleepKeeper(power: here, scheduler: clock)
        first.choose(.awakeLidClosed)
        await first.settled()
        there.isSwitchLeftByUs = true
        let second = SleepKeeper(power: there, scheduler: clock)
        await second.settled()
        #expect(mac.isSleepDisabled)
        #expect(!there.isSwitchLeftByUs)
        #expect(second.isDisabledElsewhere)
    }

    // MARK: Words

    @Test func `the words match the state`() async throws {
        let sleep = keeper()
        #expect(sleep.wording == SleepWording(title: "Спит как обычно", detail: "Уснёт сам или когда закроешь крышку."))
        sleep.choose(.awake)
        #expect(sleep.wording == SleepWording(title: "Не уснёт", detail: "Пока крышка открыта."))
        sleep.batteryChanged(Battery(level: 80, isDischarging: true))
        sleep.choose(.awakeLidClosed)
        #expect(sleep.wording.detail == "Крышку можно закрыть. На 15 % уснёт сам.")
        sleep.choose(limit: .app(AppReference(bundleID: "x", name: "Xcode")))
        #expect(sleep.wording.title == "Не уснёт, пока открыт Xcode")
        let warsaw = try #require(TimeZone(identifier: "Europe/Warsaw"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = warsaw
        let evening = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 20, minute: 5)))
        #expect(SleepKeeper.time(evening, timeZone: warsaw) == "20:05")
    }

    @Test func `a desktop Mac is not told about a lid it does not have`() {
        power.hasLid = false
        let sleep = keeper()
        #expect(!sleep.wording.detail.contains("крышк"))
        sleep.choose(.awake)
        #expect(!sleep.wording.detail.contains("крышк"))
    }
}
