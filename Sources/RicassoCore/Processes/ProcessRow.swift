import Foundation

/// One line of the process list.
public nonisolated struct ProcessRow: Equatable, Sendable {
    public var pid: Int32
    public var parent: Int32
    /// Who macOS holds responsible for it: Safari for its web pages, Terminal for a command typed into it.
    public var responsible: Int32
    public var owner: UInt32
    /// Of the executable.
    public var path: String
    public var isFrozen: Bool
    /// Started from a terminal. Such a process may be stopped by hand, with Control-Z.
    public var hasTerminal: Bool
    /// Seconds of processor time since it was started.
    public var processorTime: Double
    public var memory: Int64

    public init(
        pid: Int32, parent: Int32 = 1, responsible: Int32? = nil, owner: UInt32 = 501, path: String, isFrozen: Bool = false, hasTerminal: Bool = false,
        processorTime: Double = 0, memory: Int64 = 0
    ) {
        self.pid = pid
        self.parent = parent
        self.responsible = responsible ?? pid
        self.owner = owner
        self.path = path
        self.isFrozen = isFrozen
        self.hasTerminal = hasTerminal
        self.processorTime = processorTime
        self.memory = memory
    }

    /// The outermost `.app` in the path: helpers live inside the bundle of the app they help.
    public var appPath: String? { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }

    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }
}

/// An app that a person sees in the Dock, and where it runs.
public nonisolated struct OpenApp: Equatable, Sendable {
    public var app: AppReference
    public var pid: Int32
    public var path: String

    public init(app: AppReference, pid: Int32, path: String) {
        (self.app, self.pid, self.path) = (app, pid, path)
    }
}

public nonisolated enum ProcessFamily {
    /// The app itself and everything that works for it: helpers in its bundle, system services on its behalf, and what
    /// they have started.
    ///
    /// Commands in a terminal window are not a part of Terminal. Neither is another app that was opened from this one.
    public static func of(_ app: OpenApp, in rows: [ProcessRow], openApps: [OpenApp]) -> [ProcessRow] {
        let others = Set(openApps.map(\.pid)).subtracting([app.pid])
        let children = Dictionary(grouping: rows, by: \.parent)
        var found: [Int32: ProcessRow] = [:]
        let bundle = app.path + "/"
        var queue = rows.filter { $0.pid == app.pid || $0.responsible == app.pid || $0.path.hasPrefix(bundle) }
        while let row = queue.popLast() {
            guard found[row.pid] == nil, !others.contains(row.pid), !row.hasTerminal else { continue }
            found[row.pid] = row
            queue += children[row.pid] ?? []
        }
        return found.values.sorted { $0.pid < $1.pid }
    }
}
