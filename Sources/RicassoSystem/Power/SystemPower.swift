import Foundation
import IOKit
import IOKit.pwr_mgt
import RicassoCore

/// Sleep through the eyes of macOS.
///
/// Idle sleep is held off with a power assertion, which macOS drops by itself when the app dies. A closed lid is another
/// matter: on Apple silicon only the system-wide `pmset disablesleep` holds it, and that switch stays where it was left.
/// So a guardian process waits next to us and flips it back if we are gone.
public final class SystemPower: PowerControlling {
    public var onChange: () -> Void = {}

    private let consent: AdministratorConsent
    private let defaults: UserDefaults
    private var assertions: [IOPMAssertionID] = []
    private var guardian: Process?
    private var guardianLosses = 0

    public init(consent: AdministratorConsent = AdministratorConsent(), defaults: UserDefaults = .standard) {
        self.consent = consent
        self.defaults = defaults
    }

    // MARK: Reading

    public var hasLid: Bool { PowerRegistry.hasLid }
    public var isLidClosed: Bool { PowerRegistry.isLidClosed }
    public var isShutAway: Bool { PowerRegistry.isShutAway }
    public var isSleepDisabled: Bool { PowerRegistry.isSleepDisabled }
    public var canDisableSleep: Bool { consent.isGiven }
    public var isSwitchLeftByUs: Bool { defaults.bool(forKey: SleepGuardian.ownershipKey) }
    public var isLidHeldByOthers: Bool { PowerRegistry.isLidHeld(exceptBy: getpid()) }

    // MARK: Idle sleep

    public func holdIdleSleep(_ hold: IdleHold) throws {
        // The new assertion is taken before the old one is dropped, so there is no moment without any.
        let old = assertions
        assertions = []
        let name = hold.coversLid ? PowerRegistry.lidName : PowerRegistry.awakeName
        var wanted = [(kIOPMAssertPreventUserIdleSystemSleep, name)]
        if hold.keepsDisplayOn { wanted.append((kIOPMAssertPreventUserIdleDisplaySleep, name)) }
        for (type, name) in wanted {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), name as CFString, &id)
            guard result == kIOReturnSuccess else {
                release(assertions)
                assertions = old
                throw PowerError.assertion(result)
            }
            assertions.append(id)
        }
        release(old)
    }

    public func releaseIdleSleep() {
        release(assertions)
        assertions = []
    }

    private func release(_ ids: [IOPMAssertionID]) {
        ids.forEach { IOPMAssertionRelease($0) }
    }

    // MARK: The lid

    public func askForPermission() async throws {
        try await consent.ask()
    }

    public func setSleepDisabled(_ disabled: Bool) async throws {
        if disabled {
            // Written down first: if the power goes out right after the switch, the next launch knows whose it was.
            defaults.set(true, forKey: SleepGuardian.ownershipKey)
            startGuardian()
        }
        do {
            try await consent.runSwitch(disabled: disabled)
            try await waitForSwitch(disabled)
            Journal.note("system sleep \(disabled ? "off" : "on")")
        } catch {
            Journal.trouble("system sleep did not switch \(disabled ? "off" : "on"): \(error.localizedDescription)")
            if disabled {
                // "No answer yet" is not "no": the command may still go through later, with nobody left to undo it.
                try? await consent.runSwitch(disabled: false)
                leaveSwitch()
            }
            throw error
        }
        if !disabled { leaveSwitch() }
    }

    public func leaveSwitch() {
        defaults.removeObject(forKey: SleepGuardian.ownershipKey)
        stopGuardian()
    }

    /// `pmset` answers before the kernel does.
    private func waitForSwitch(_ disabled: Bool) async throws {
        for _ in 0..<60 {
            if isSleepDisabled == disabled { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw PowerError.switchIgnored
    }

    public func sleepNow() { PowerRegistry.sleepNow() }

    // MARK: Guardian

    private func startGuardian() {
        guard guardian == nil, let executable = Bundle.main.executableURL else { return }
        let process = Process()
        process.executableURL = executable
        process.arguments = [SleepGuardian.flag, String(getpid())]
        process.terminationHandler = { [weak self] ended in
            let pid = ended.processIdentifier
            Task { @MainActor in self?.guardianEnded(pid) }
        }
        do {
            try process.run()
            guardian = process
        } catch {
            // Without a guardian the mode still works; the next launch cleans up instead.
            Journal.trouble("no guardian: \(error.localizedDescription)")
        }
    }

    private func stopGuardian() {
        guard let guardian else { return }
        self.guardian = nil
        guardianLosses = 0
        if guardian.isRunning { kill(guardian.processIdentifier, SIGKILL) }
    }

    /// It was not us who stopped it. On its way out it may have given sleep back, so everybody looks again.
    private func guardianEnded(_ pid: pid_t) {
        guard guardian?.processIdentifier == pid else { return }
        guardian = nil
        guardianLosses += 1
        Journal.trouble("the guardian is gone, time \(guardianLosses)")
        if guardianLosses <= 3 { startGuardian() }
        onChange()
    }
}

nonisolated enum PowerError: LocalizedError, Equatable {
    case assertion(IOReturn)
    case switchIgnored
    case command(String)
    case rule(String)

    var errorDescription: String? {
        switch self {
        case .assertion(let code): L("запрос не принят (\(String(format: "0x%08x", UInt32(bitPattern: code))))", "the request was not accepted (\(String(format: "0x%08x", UInt32(bitPattern: code))))")
        case .switchIgnored: L("сон не переключился", "sleep did not switch")
        case .command(let text): text
        case .rule(let text): L("разрешение не сохранилось: \(text)", "the permission was not saved: \(text)")
        }
    }
}
