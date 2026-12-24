import AppKit
import RicassoSystem

// The same program in its second role: no window, no icon, only waiting for the first one to end.
if let pid = SleepGuardian.watchedProcess(in: CommandLine.arguments) {
    SleepGuardian.run(watching: pid)
    exit(0)
}
// And in its last: show the password dialog, while the first one goes on working.
if let errand = AdministratorErrand(arguments: CommandLine.arguments) {
    exit(errand.run())
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
