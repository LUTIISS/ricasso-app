import Darwin
import Foundation

/// A second copy of the app with one job: wait until the first one is gone, then give the Mac its sleep back.
///
/// Runs without a window, an icon or a run loop. A crash or Force Quit of the app does not touch it.
public nonisolated enum SleepGuardian {
    public static let flag = "--give-sleep-back-after"
    /// Set for as long as the system switch is ours to flip back.
    static let ownershipKey = "sleepSwitchIsOurs"
    static let command = ["/usr/bin/sudo", "-n"] + AdministratorConsent.command(disabled: false)

    /// The process to wait for, when the app was started as a guardian.
    public static func watchedProcess(in arguments: [String]) -> pid_t? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return pid_t(arguments[index + 1])
    }

    public static func run(watching pid: pid_t) {
        let end = waitForEnd(of: pid, orSignals: [SIGTERM, SIGHUP, SIGINT])
        // Ricasso in another account still covers the lid: the switch is its business now.
        guard !PowerRegistry.isLidHeld(exceptBy: pid) else {
            UserDefaults.standard.removeObject(forKey: ownershipKey)
            return
        }
        let isBack = giveSleepBack(isOff: { PowerRegistry.isSleepDisabled }, flip: flip, pause: { Thread.sleep(forTimeInterval: $0) })
        // The note stays when it did not work. The next launch reads it and tries again.
        guard isBack else { return }
        UserDefaults.standard.removeObject(forKey: ownershipKey)
        // The lid was closed all along, and macOS will not look at it again by itself. Not while logging out, though.
        if end == .processEnded, PowerRegistry.isShutAway { PowerRegistry.sleepNow() }
    }

    enum End: Equatable {
        case processEnded
        case signal(Int32)
    }

    /// Returns when the process ends, or when this one is asked to end (logging out, shutting down).
    static func waitForEnd(of pid: pid_t, orSignals signals: [Int32] = []) -> End {
        let queue = kqueue()
        guard queue >= 0 else { return .processEnded }
        defer { close(queue) }
        signals.forEach { signal($0, SIG_IGN) }
        var changes = [kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT), fflags: NOTE_EXIT, data: 0, udata: nil)]
        changes += signals.map { kevent(ident: UInt($0), filter: Int16(EVFILT_SIGNAL), flags: UInt16(EV_ADD), fflags: 0, data: 0, udata: nil) }
        var event = kevent()
        while true {
            let count = kevent(queue, &changes, Int32(changes.count), &event, 1, nil)
            if count > 0 { return event.filter == Int16(EVFILT_SIGNAL) ? .signal(Int32(event.ident)) : .processEnded }
            // An error here means that the process was already gone when we started to watch.
            if count < 0, errno != EINTR { return .processEnded }
            changes = []
        }
    }

    /// `pmset` reports success even when nothing was written, so the kernel has the last word. `true` when sleep is back.
    static func giveSleepBack(isOff: () -> Bool, flip: () -> Void, pause: (TimeInterval) -> Void) -> Bool {
        for wait: TimeInterval in [2, 5, 15, 30, 60] {
            guard isOff() else { return true }
            flip()
            for _ in 0..<60 where isOff() { pause(0.05) }
            guard isOff() else { return true }
            pause(wait)
        }
        return !isOff()
    }

    private static func flip() {
        let process = Process()
        process.executableURL = URL(filePath: command[0])
        process.arguments = Array(command.dropFirst())
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        // Not `waitUntilExit`, see `Shell`: nobody is left to help a guardian that waits for ever.
        _ = waitForEnd(of: process.processIdentifier)
    }
}
