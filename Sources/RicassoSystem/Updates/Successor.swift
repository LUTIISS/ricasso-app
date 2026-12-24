import Foundation
import RicassoCore

/// Opens what lies in the place of the app once the app has quit.
///
/// The app cannot do it by itself: while it runs, the new one would find it and step back. The new version is not asked to do
/// it either, because the old one cannot know which errands that one understands. So the shell waits, however long it takes.
public enum Successor {
    /// Right after the end macOS may still take the old one for running, and then nothing is opened. So with a short breath,
    /// and once more if it did not work.
    private static let script = """
    old=$1; shift
    while /bin/kill -0 "$old" 2> /dev/null; do /bin/sleep 0.1; done
    /bin/sleep 0.3
    "$@" || { /bin/sleep 1; "$@"; }
    """

    /// In the background (`-g`): whoever goes on typing somewhere else must not lose the keyboard to an app without a window.
    public static func call(after pid: pid_t = getpid(), with opener: [String] = ["/usr/bin/open", "-g"], for app: URL = Bundle.main.bundleURL) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", script, "ricasso", "\(pid)"] + opener + [app.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { Journal.trouble("update: nobody to open the new version: \(error.localizedDescription)") }
    }
}
