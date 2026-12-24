import Foundation
import IOKit
import IOKit.pwr_mgt

/// The facts about sleep, straight from the kernel. Used by the app and by its guardian, which has no app around it.
nonisolated enum PowerRegistry {
    static var hasLid: Bool { property(kAppleClamshellStateKey) != nil }
    static var isLidClosed: Bool { property(kAppleClamshellStateKey) as? Bool ?? false }
    static var isSleepDisabled: Bool { property("SleepDisabled") as? Bool ?? false }

    /// The lid is closed and the kernel says that it should mean sleep. It knows about external displays and the power
    /// cable. Counting displays ourselves does not work: in an account that is not in front every display looks external.
    static var isShutAway: Bool { isLidClosed && property(kAppleClamshellCausesSleepKey) as? Bool == true }

    private static func property(_ key: String) -> Any? {
        let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard rootDomain != 0 else { return nil }
        defer { IOObjectRelease(rootDomain) }
        return IORegistryEntryCreateCFProperty(rootDomain, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static let awakeName = "Ricasso keeps this Mac awake"
    /// All accounts of a Mac share one switch. This name tells the others that the lid is covered from here. It goes
    /// away together with the process, so it never lies.
    static let lidName = "Ricasso keeps this Mac awake with the lid closed"

    static func isLidHeld(exceptBy pid: pid_t) -> Bool {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let byProcess = all?.takeRetainedValue() as? [Int: [[String: Any]]] else { return false }
        return byProcess.contains { owner, assertions in
            owner != Int(pid) && assertions.contains { $0[kIOPMAssertionNameKey] as? String == lidName }
        }
    }

    static func sleepNow() {
        let port = IOPMFindPowerManagement(kIOMainPortDefault)
        guard port != 0 else { return }
        IOPMSleepSystem(port)
        IOServiceClose(port)
    }
}
