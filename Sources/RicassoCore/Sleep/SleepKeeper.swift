import Foundation
import Observation

/// Keeps the Mac awake as asked, and gives sleep back when the reason is gone.
///
/// The user's choice (`mode`) and the state of the system are separate things: flipping the system switch takes time and
/// can fail. `settle()` brings the system to the last choice, however fast the choices change. What cannot be done now
/// is tried again until it works: a Mac that stays awake in a bag is the worst thing this app can do.
@Observable
public final class SleepKeeper {
    public private(set) var mode: SleepMode = .asUsual
    public private(set) var limit: SleepLimit = .none
    public private(set) var problem: SleepProblem?
    /// Why the previous session ended by itself. Cleared by the next choice.
    public private(set) var ending: SleepEnding?
    /// Sleep is off for the whole Mac, and it was not us. Then none of the three positions is true until one is chosen.
    public private(set) var isDisabledElsewhere = false
    /// The session is over, but macOS has not given sleep back yet.
    public private(set) var isReturning = false
    /// The switch takes longer than usual. Until it answers, the lid is not covered.
    public private(set) var isSlow = false
    public private(set) var battery: Battery?
    public private(set) var isSettling = false

    public var keepsDisplayOn: Bool {
        didSet { if keepsDisplayOn != oldValue { settleSoon() } }
    }
    /// On battery the session ends at this charge.
    public var batteryFloor: Int {
        didSet { checkBattery() }
    }

    public var hasLid: Bool { power.hasLid }
    public var isActive: Bool { mode != .asUsual }
    /// The Mac will not fall asleep as usual, whoever is behind it.
    public var isMacAwake: Bool { isActive || isDisabledElsewhere || isReturning }

    /// Called when a session has ended by itself and sleep really is back, so that the app can say it out loud.
    @ObservationIgnored public var onEnding: (SleepEnding) -> Void = { _ in }

    @ObservationIgnored private let power: any PowerControlling
    @ObservationIgnored private let scheduler: any Scheduling
    @ObservationIgnored private var timer: (any ScheduledAction)?
    @ObservationIgnored private var nextCheck: (any ScheduledAction)?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var held: IdleHold?
    @ObservationIgnored private var heat = Heat.normal
    /// We flipped the system switch, so we have to flip it back.
    @ObservationIgnored private var ownsSwitch = false
    /// The user decided over a foreign switch. Then it goes off even if somebody in another account still holds it.
    @ObservationIgnored private var isTakingOver = false
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var unannounced: SleepEnding?
    @ObservationIgnored private var isShuttingDown = false
    /// What was chosen before it turned out that a password is needed.
    @ObservationIgnored private var awaitingConsent: SleepMode?

    /// While the lid is covered, the switch is looked at this often: it can be flipped from Terminal at any time.
    static let checkInterval: TimeInterval = 60
    static let retryIntervals: [TimeInterval] = [5, 15, 60]
    static let slowAfter: TimeInterval = 1.5

    public init(power: any PowerControlling, scheduler: any Scheduling, keepsDisplayOn: Bool = false, batteryFloor: Int = 15) {
        self.power = power
        self.scheduler = scheduler
        self.keepsDisplayOn = keepsDisplayOn
        self.batteryFloor = batteryFloor
        if power.isSwitchLeftByUs {
            // The note can be older than a session that another account has started since.
            if power.isSleepDisabled, !power.isLidHeldByOthers { ownsSwitch = true } else { power.leaveSwitch() }
        }
        power.onChange = { [weak self] in self?.refresh() }
        lookAtSwitch()
        if ownsSwitch { settleSoon() }
    }

    // MARK: Choices

    public func choose(_ newMode: SleepMode) {
        ending = nil
        problem = nil
        awaitingConsent = nil
        if newMode != .asUsual, let battery, battery.isDischarging, battery.level <= batteryFloor {
            problem = .batteryBelowFloor(level: battery.level, floor: batteryFloor)
            return
        }
        if newMode == .awakeLidClosed, heat == .dangerous {
            problem = .tooHot
            return
        }
        // The lid needs the system switch on, and a switch that is already on has to go off before any other choice
        // becomes true.
        if newMode == .awakeLidClosed || isDisabledElsewhere || ownsSwitch, !power.canDisableSleep {
            awaitingConsent = newMode
            problem = .needsPermission
            return
        }
        if isDisabledElsewhere, newMode != .awakeLidClosed {
            // The switch is on, and the person at the Mac wants it off, whoever has put it on. Covering the lid is
            // different: then we only join in, with a note and a guardian of our own.
            ownsSwitch = true
            isTakingOver = true
        }
        isDisabledElsewhere = false
        if newMode == .asUsual {
            stop()
        } else {
            mode = newMode
            settleSoon()
        }
    }

    /// Asks for the administrator's consent and, once given, does what was chosen before the question came up.
    public func giveConsent() async {
        let chosen = awaitingConsent ?? .awakeLidClosed
        do {
            try await power.askForPermission()
            choose(chosen)
        } catch is CancellationError {
            // The password dialog was closed: nothing changed, nothing to explain.
            problem = nil
        } catch {
            problem = .failed(error.localizedDescription)
        }
    }

    public func dismissProblem() {
        problem = nil
        awaitingConsent = nil
    }

    public func choose(_ duration: SleepDuration) {
        choose(limit: .date(duration.end(from: scheduler.now)))
    }

    public func choose(limit newLimit: SleepLimit) {
        limit = newLimit
        timer?.cancel()
        timer = nil
        if case .date(let date) = newLimit {
            timer = scheduler.schedule(at: date) { [weak self] in
                guard let self, limit == newLimit else { return }
                // The clock was set back while the timer was running: it is not time yet, so wait on.
                if scheduler.now < date { choose(limit: newLimit) } else { checkTime() }
            }
        }
    }

    // MARK: Events

    public func batteryChanged(_ newBattery: Battery?) {
        battery = newBattery
        if case .batteryBelowFloor = problem, newBattery.map({ !$0.isDischarging || $0.level > batteryFloor }) ?? true { problem = nil }
        checkBattery()
        checkHeat()
    }

    public func heatChanged(_ newHeat: Heat) {
        heat = newHeat
        if problem == .tooHot, newHeat != .dangerous { problem = nil }
        checkHeat()
    }

    public func appClosed(bundleID: String) {
        guard isActive, case .app(let app) = limit, app.bundleID == bundleID else { return }
        end(.appClosed(app.name))
    }

    /// Timers stand still while the Mac sleeps, and the switch can be flipped from Terminal. Everything is checked again
    /// after waking up, when the lid moves, whenever the panel opens and once a minute while the lid is covered.
    public func refresh() {
        checkTime()
        checkBattery()
        checkHeat()
        guard !isSettling else { return }
        lookAtSwitch()
        if ownsSwitch, mode == .awakeLidClosed, !power.isSleepDisabled {
            // Somebody gave sleep back: in Terminal, or in another account. That was a decision, not an accident.
            power.leaveSwitch()
            ownsSwitch = false
            end(.returnedElsewhere)
        } else if ownsSwitch != (mode == .awakeLidClosed) {
            settleSoon()
        }
        checkLater()
    }

    /// Before the app quits: nobody would look after the session any more.
    public func shutDown() async {
        isShuttingDown = true
        stop()
        await settled()
        nextCheck?.cancel()
    }

    /// Waits until the system matches the last choice, or until that has failed.
    public func settled() async {
        while let settling { await settling.value }
    }

    // MARK: Over a restart

    public var session: SleepSession? { isActive ? SleepSession(mode: mode, limit: limit, left: scheduler.now) : nil }

    /// Can the app be gone for a second without the Mac falling asleep? With the lid open nothing happens that fast. Shut away
    /// it sleeps the moment the switch goes back.
    public var canPause: Bool { !isReturning && !(isActive && power.isShutAway) }

    /// Goes on where the run before has stopped a moment ago. Everything that would end the session is looked at again.
    public func resume(_ session: SleepSession, isRunning: (AppReference) -> Bool) {
        guard abs(scheduler.now.timeIntervalSince(session.left)) < SleepSession.patience else { return }
        choose(session.mode)
        guard isActive else { return }
        choose(limit: session.limit)
        if case .app(let app) = session.limit, !isRunning(app) { appClosed(bundleID: app.bundleID) }
    }

    // MARK: Endings

    private func checkTime() {
        guard isActive, case .date(let date) = limit, scheduler.now >= date else { return }
        end(.timeUp)
    }

    private func checkBattery() {
        guard isActive, let battery, battery.isDischarging, battery.level <= batteryFloor else { return }
        end(.batteryLow(battery.level))
    }

    /// With the switch on, macOS skips its own emergency sleep as well, so the brake is here. Shut and on battery most
    /// likely means "in a bag": there "hot" is enough.
    private func checkHeat() {
        guard mode == .awakeLidClosed else { return }
        let isInBag = power.isLidClosed && battery?.isDischarging == true
        if heat == .dangerous || (heat == .hot && isInBag) { end(.tooHot) }
    }

    private func end(_ reason: SleepEnding) {
        stop()
        ending = reason
        unannounced = reason
    }

    private func stop() {
        mode = .asUsual
        choose(limit: .none)
        settleSoon()
    }

    // MARK: Settling

    private func settleSoon() {
        guard settling == nil else { return }
        isSettling = true
        let slow = scheduler.schedule(at: scheduler.now.addingTimeInterval(Self.slowAfter)) { [weak self] in
            guard let self, isSettling else { return }
            isSlow = true
            isReturning = ownsSwitch && mode != .awakeLidClosed
        }
        settling = Task { [weak self] in
            await self?.settle()
            slow.cancel()
            self?.finishSettling()
        }
    }

    private func finishSettling() {
        settling = nil
        isSettling = false
        isSlow = false
        lookAtSwitch()
        isReturning = ownsSwitch && mode != .awakeLidClosed
        if !isReturning, let reason = unannounced {
            unannounced = nil
            onEnding(reason)
        }
        checkLater()
    }

    /// The choice can change while the switch is being flipped, so every step looks at it again.
    private func settle() async {
        while true {
            holdIdleSleep()
            let wantsSwitch = mode == .awakeLidClosed
            guard wantsSwitch != ownsSwitch else { return }
            if !wantsSwitch, !isTakingOver, power.isLidHeldByOthers {
                // Ricasso in another account still needs it. The last one to leave switches it back.
                power.leaveSwitch()
                ownsSwitch = false
                continue
            }
            do {
                try await power.setSleepDisabled(wantsSwitch)
                ownsSwitch = wantsSwitch
                isTakingOver = false
                failures = 0
                if mode == .asUsual { problem = nil }
                // The lid was closed all along. macOS missed that moment, so it has to be told.
                if !wantsSwitch, mode != .awakeLidClosed, power.isShutAway, !isShuttingDown { power.sleepNow() }
            } catch {
                // The consent can be withdrawn behind our back, then the way out is to ask for it again.
                problem = power.canDisableSleep ? .failed(error.localizedDescription) : .needsPermission
                awaitingConsent = mode
                // Giving sleep back failed: it stays ours, and `checkLater` tries again.
                guard wantsSwitch else {
                    failures += 1
                    return
                }
                // Do not pretend: a closed lid is not covered, the rest still is.
                if mode == .awakeLidClosed { mode = .awake }
            }
        }
    }

    private func checkLater() {
        nextCheck?.cancel()
        nextCheck = nil
        guard ownsSwitch, !isShuttingDown else { return }
        let interval = isReturning ? Self.retryIntervals[min(max(failures - 1, 0), Self.retryIntervals.count - 1)] : Self.checkInterval
        nextCheck = scheduler.schedule(at: scheduler.now.addingTimeInterval(interval)) { [weak self] in self?.refresh() }
    }

    private func holdIdleSleep() {
        let wanted = isActive ? IdleHold(keepsDisplayOn: keepsDisplayOn, coversLid: mode == .awakeLidClosed) : nil
        guard wanted != held else { return }
        guard let wanted else {
            power.releaseIdleSleep()
            held = nil
            return
        }
        do {
            try power.holdIdleSleep(wanted)
            held = wanted
        } catch {
            problem = .failed(error.localizedDescription)
            mode = .asUsual
            choose(limit: .none)
        }
    }

    private func lookAtSwitch() {
        isDisabledElsewhere = power.isSleepDisabled && !ownsSwitch
    }
}
