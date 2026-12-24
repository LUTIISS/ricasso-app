import AppKit
import Darwin

/// The app a sound-making process belongs to. Chrome plays from a helper three folders deep, Safari from a system service:
/// a person knows them as Chrome and Safari.
nonisolated struct AppIdentity: Hashable, Sendable {
    let id: String
    let name: String

    /// `nil` for system services, for processes of other accounts, and for this app itself.
    ///
    /// `includingCalls` also names the service behind FaceTime. It listens, so it matters for the microphone. It does
    /// not get a fader: during a call macOS turns down everything but the call, and a call that passes through Ricasso
    /// would count as "everything else".
    static func of(process pid: pid_t, includingCalls: Bool = false) -> AppIdentity? {
        guard pid > 0, pid != getpid(), owner(of: pid) == getuid() else { return nil }
        let path = path(of: pid)
        let url = (includingCalls ? path.flatMap(serviceApp) : nil) ?? appURL(for: path) ?? appURL(for: Self.path(of: responsibleProcess(for: pid)))
        guard let url, !isSystemService(url) else { return nil }
        let bundle = Bundle(url: url)
        let id = bundle?.bundleIdentifier ?? url.path
        guard id != Bundle.main.bundleIdentifier else { return nil }
        return AppIdentity(id: id, name: name(of: url))
    }

    /// The outermost `.app` in the path: helpers live inside the bundle of the app they help.
    static func appURL(for path: String?) -> URL? {
        guard let path, let range = path.range(of: ".app/") else { return nil }
        return URL(filePath: String(path[..<range.lowerBound]) + ".app", directoryHint: .isDirectory)
    }

    /// Calls in FaceTime and from the iPhone are made by a system service. People know them as FaceTime.
    static func serviceApp(for path: String) -> URL? {
        path.hasSuffix("/avconferenced") ? URL(filePath: "/System/Applications/FaceTime.app", directoryHint: .isDirectory) : nil
    }

    static func isSystemService(_ url: URL) -> Bool {
        url.path.hasPrefix("/System/Library/")
    }

    static func name(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }

    static func owner(of pid: pid_t) -> uid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&query, u_int(query.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ucred.cr_uid
    }

    /// Who macOS holds responsible for a process: Safari for its web content service, Terminal for a command it runs.
    /// Not in the public headers, so the app does without it when it is missing.
    static func responsibleProcess(for pid: pid_t) -> pid_t {
        typealias Function = @convention(c) (pid_t) -> pid_t
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return pid }
        let responsible = unsafeBitCast(symbol, to: Function.self)(pid)
        return responsible > 0 ? responsible : pid
    }
}
