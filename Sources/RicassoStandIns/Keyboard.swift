import CoreGraphics
import Foundation

/// A key window takes the keyboard away from whoever is typing. The few tests that need one run only where nobody is: in an
/// account that is not in front, and on the machines of GitHub.
public nonisolated enum Keyboard {
    public static var isFree: Bool {
        if ProcessInfo.processInfo.environment["CI"] != nil { return true }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["kCGSSessionOnConsoleKey"] as? Bool == false
    }
}
