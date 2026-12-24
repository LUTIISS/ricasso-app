import AppKit
import Darwin
import RicassoCore

/// The processes of this Mac, from the kernel.
public nonisolated enum ProcessList {
    /// Who runs, who started whom, who is stopped. Cheap enough to ask every time the panel opens.
    public static func rows(of owner: uid_t? = nil) -> [ProcessRow] {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&query, u_int(query.count), nil, &size, nil, 0) == 0 else { return [] }
        // New processes may start between the two calls.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 64)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, u_int(query.count), &list, &size, nil, 0) == 0 else { return [] }
        return list.prefix(size / MemoryLayout<kinfo_proc>.stride).compactMap { info -> ProcessRow? in
            let pid = info.kp_proc.p_pid
            let uid = info.kp_eproc.e_ucred.cr_uid
            guard pid > 0, owner == nil || owner == uid, Int32(info.kp_proc.p_stat) != SZOMB else { return nil }
            // A process whose file is gone still has a name, or the first sixteen letters of it.
            let path = AppIdentity.path(of: pid) ?? shortName(of: info)
            return ProcessRow(
                pid: pid, parent: info.kp_eproc.e_ppid, responsible: AppIdentity.responsibleProcess(for: pid), owner: uid, path: path,
                isFrozen: isFrozen(pid), hasTerminal: info.kp_eproc.e_tdev != -1
            )
        }
    }

    private static func shortName(of info: kinfo_proc) -> String {
        withUnsafeBytes(of: info.kp_proc.p_comm) { bytes in String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Quick: nothing but one question for every process of this account.
    static func isAnyoneFrozen(of owner: uid_t) -> Bool {
        var pids = [pid_t](repeating: 0, count: Int(proc_listpids(UInt32(PROC_UID_ONLY), owner, nil, 0)) / MemoryLayout<pid_t>.size + 64)
        let size = proc_listpids(UInt32(PROC_UID_ONLY), owner, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(size) / MemoryLayout<pid_t>.size).contains(where: isFrozen)
    }

    static func isFrozen(_ pid: pid_t) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return isFrozen(status: info.pbi_status, flags: info.pbi_flags, suspendCount: suspendCount(of: pid))
    }

    /// Stopped by a signal, or paused by macOS because there was no room left for the swap.
    ///
    /// In the process list a paused app looks awake, only a flag of the kernel gives it away. That flag stays for good, even
    /// when the app has long been going on. So the kernel is asked a second question: is the task suspended right now. The
    /// answer alone would not do either: macOS suspends pages of the browser in the background, and that is as it should be.
    /// An app that stands at a breakpoint in Xcode is stopped on purpose.
    ///
    /// The second question takes longer than the first, so it is asked only about the marked ones.
    static func isFrozen(status: UInt32, flags: UInt32, suspendCount: @autoclosure () -> Int?) -> Bool {
        if flags & UInt32(PROC_FLAG_TRACED) != 0 { return false }
        let isMarked = status == UInt32(SSTOP) || flags & UInt32(PROC_FLAG_PA_SUSP) != 0
        return isMarked && suspendCount() != 0
    }

    /// `nil` when the kernel does not tell, as for processes of other accounts.
    static func suspendCount(of pid: pid_t) -> Int? {
        var port = mach_port_name_t(MACH_PORT_NULL)
        guard task_name_for_pid(mach_task_self_, pid, &port) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, port) }
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(port, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.suspend_count) : nil
    }

    /// Tells a process to go on. For one that was never stopped it means nothing.
    @discardableResult
    public static func wake(_ pid: pid_t) -> Bool { kill(pid, SIGCONT) == 0 }

    /// The table with processor time and memory, for all accounts. `ps` is allowed to see more than this app is.
    public static func loadedRows() async -> [ProcessRow] {
        let result = await Shell.run("/bin/ps", ["-axo", "pid=,ppid=,uid=,stat=,tty=,time=,rss=,comm="], limit: 5)
        let own = getuid()
        return rows(parsing: result.output).map { row in
            var row = row
            row.responsible = AppIdentity.responsibleProcess(for: row.pid)
            // The number from Activity Monitor. For processes of other accounts macOS does not give it away.
            if row.owner == own, let footprint = footprint(of: row.pid) { row.memory = footprint }
            return row
        }
    }

    static func rows(parsing table: String) -> [ProcessRow] {
        table.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 7, omittingEmptySubsequences: true)
            guard fields.count == 8, let pid = Int32(fields[0]), let parent = Int32(fields[1]), let owner = UInt32(fields[2]), let kilobytes = Int64(fields[6]) else { return nil }
            return ProcessRow(
                pid: pid, parent: parent, owner: owner, path: fields[7].trimmingCharacters(in: .whitespaces), isFrozen: fields[3].hasPrefix("T"),
                hasTerminal: fields[4] != "??", processorTime: seconds(fields[5]), memory: kilobytes * 1024
            )
        }
    }

    /// `147:55.05` is minutes and seconds. Long-lived processes simply have many minutes.
    static func seconds(_ text: Substring) -> Double {
        text.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }

    private static func footprint(of pid: pid_t) -> Int64? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return result == 0 ? Int64(info.ri_phys_footprint) : nil
    }
}

/// Finds apps that are stopped and wakes them, together with their helpers.
public enum FrozenApps {
    public static func find() -> [AppReference] {
        // Almost always nobody is, and then it does not matter who belongs to whom.
        guard ProcessList.isAnyoneFrozen(of: getuid()) else { return [] }
        let rows = ProcessList.rows(of: getuid())
        let apps = openApps()
        return apps.filter { ProcessFamily.of($0, in: rows, openApps: apps).contains(where: \.isFrozen) }.map(\.app)
    }

    public static func wake(_ apps: [AppReference]) {
        let rows = ProcessList.rows(of: getuid())
        let open = openApps()
        for app in open where apps.contains(app.app) {
            let family = ProcessFamily.of(app, in: rows, openApps: open)
            // Only these. A helper that macOS has put to sleep on purpose would start to work for nothing.
            let frozen = family.filter(\.isFrozen)
            frozen.forEach { ProcessList.wake($0.pid) }
            Journal.note("woke \(app.app.bundleID): \(frozen.count) of \(family.count) were stopped")
        }
    }

    /// Apps with a window, in this account. This one is left out: it is not frozen when somebody presses its button.
    private static func openApps() -> [OpenApp] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app != .current, let id = app.bundleIdentifier, let url = app.bundleURL else { return nil }
            return OpenApp(app: AppReference(bundleID: id, name: app.localizedName ?? AppIdentity.name(of: url)), pid: app.processIdentifier, path: url.path)
        }
    }
}
