import Foundation

/// What the sleep keeper needs from macOS. The real one lives in RicassoSystem.
public protocol PowerControlling: AnyObject {
    /// `false` on desktop Macs.
    var hasLid: Bool { get }
    var isLidClosed: Bool { get }
    /// The lid is closed and macOS would have put the Mac to sleep for it: nobody is working on external displays.
    var isShutAway: Bool { get }
    /// The system-wide switch behind `pmset disablesleep`. Anyone with admin rights can flip it, so it is read, never assumed.
    var isSleepDisabled: Bool { get }
    /// The switch can be flipped without asking for a password.
    var canDisableSleep: Bool { get }
    /// A previous run flipped the switch and never flipped it back, for example because the power went out.
    var isSwitchLeftByUs: Bool { get }
    /// Ricasso in another account of this Mac covers the lid right now. There is one switch for all accounts.
    var isLidHeldByOthers: Bool { get }
    /// Something about the switch may have changed without us.
    var onChange: () -> Void { get set }

    func holdIdleSleep(_ hold: IdleHold) throws
    func releaseIdleSleep()
    func setSleepDisabled(_ disabled: Bool) async throws
    /// The switch is somebody else's business from now on.
    func leaveSwitch()
    /// Shows the system password dialog. Throws `CancellationError` when it is dismissed.
    func askForPermission() async throws
    func sleepNow()
}

public nonisolated struct IdleHold: Equatable, Sendable {
    public var keepsDisplayOn: Bool
    /// Seen by Ricasso in other accounts, so that they leave the switch alone.
    public var coversLid: Bool

    public init(keepsDisplayOn: Bool, coversLid: Bool) {
        self.keepsDisplayOn = keepsDisplayOn
        self.coversLid = coversLid
    }
}

public nonisolated struct Battery: Equatable, Sendable {
    public var level: Int
    public var isDischarging: Bool

    public init(level: Int, isDischarging: Bool) {
        self.level = level
        self.isDischarging = isDischarging
    }
}

public nonisolated enum Heat: Sendable {
    case normal, hot, dangerous
}

/// Runs an action at a moment in time. Tests move the time by hand.
public protocol Scheduling: AnyObject {
    var now: Date { get }
    func schedule(at date: Date, _ action: @escaping @MainActor () -> Void) -> any ScheduledAction
}

public protocol ScheduledAction: AnyObject {
    func cancel()
}
