import Foundation
import IOKit
import IOKit.pwr_mgt

/// Calls back when the lid is opened or closed.
@MainActor public final class LidWatcher {
    private let onChange: () -> Void
    private var port: IONotificationPortRef?
    private var notification: io_object_t = 0

    public init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        let rootDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard rootDomain != 0 else { return }
        defer { IOObjectRelease(rootDomain) }
        port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        IOServiceAddInterestNotification(port, rootDomain, kIOGeneralInterest, { context, _, type, _ in
            // `kIOPMMessageClamshellStateChange` is a macro that Swift cannot import: iokit_family_msg(sub_iokit_powermanagement, 0x100).
            guard type == 0xE003_4100, let context else { return }
            let watcher = Unmanaged<LidWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.onChange() }
        }, Unmanaged.passUnretained(self).toOpaque(), &notification)
    }

    isolated deinit {
        if notification != 0 { IOObjectRelease(notification) }
        if let port { IONotificationPortDestroy(port) }
    }
}
