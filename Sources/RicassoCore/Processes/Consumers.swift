import Foundation
import Observation

/// An app or a system service together with everything that works for it, and what it costs the Mac.
public nonisolated struct Consumer: Identifiable, Equatable, Sendable {
    public enum Owner: Sendable {
        case me, anotherAccount, system
    }

    public var id: String
    public var name: String
    /// Of the app, for its icon. Services have none.
    public var appPath: String?
    public var owner: Owner
    /// From 0 to 1, a share of all cores together, like in the graph above the list.
    public var processor: Double
    public var memory: Int64
    public var processes: Int

    public init(id: String, name: String, appPath: String? = nil, owner: Owner = .me, processor: Double, memory: Int64, processes: Int = 1) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.owner = owner
        self.processor = processor
        self.memory = memory
        self.processes = processes
    }
}

/// Who takes the processor and the memory right now.
@Observable
public final class Consumers {
    public nonisolated enum Order: String, CaseIterable, Sendable {
        case processor, memory
    }

    public private(set) var all: [Consumer] = []
    public var order = Order.memory

    @ObservationIgnored private let read: () async -> [ProcessRow]
    @ObservationIgnored private let me: UInt32
    @ObservationIgnored private let cores: Int
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var before: (date: Date, times: [Int32: Double])?

    public init(
        me: UInt32 = 501, cores: Int = 1, now: @escaping () -> Date = { .now }, read: @escaping () async -> [ProcessRow] = { [] }
    ) {
        self.me = me
        self.cores = max(cores, 1)
        self.now = now
        self.read = read
    }

    public func top(_ count: Int) -> [Consumer] {
        let sorted = all.sorted { first, second in
            switch order {
            case .processor: (first.processor, first.memory) > (second.processor, second.memory)
            case .memory: (first.memory, first.processor) > (second.memory, second.processor)
            }
        }
        return Array(sorted.prefix(count))
    }

    /// What the graph shows and the list cannot explain: the kernel itself, and processes that came and went between two looks.
    public func unexplained(of total: Double) -> Double {
        let known = all.reduce(0) { $0 + $1.processor }
        return known > 0 ? max(total - known, 0) : 0
    }

    /// Two looks make a speed. The first one knows only the memory.
    public func look() async {
        let rows = await read()
        guard !rows.isEmpty else { return }
        let date = now()
        let seconds = before.map { date.timeIntervalSince($0.date) } ?? 0
        all = Self.group(rows, since: before?.times ?? [:], seconds: seconds, cores: cores, me: me)
        before = (date, Dictionary(rows.map { ($0.pid, $0.processorTime) }, uniquingKeysWith: { first, _ in first }))
    }

    /// The old numbers are of no use after a break: the next look starts anew.
    public func forget() { before = nil }

    static func group(_ rows: [ProcessRow], since before: [Int32: Double], seconds: TimeInterval, cores: Int, me: UInt32) -> [Consumer] {
        let paths = Dictionary(rows.map { ($0.pid, $0.appPath) }, uniquingKeysWith: { first, _ in first })
        var found: [String: Consumer] = [:]
        for row in rows {
            // A command typed into a terminal is itself, not the terminal.
            let appPath = row.appPath ?? (row.hasTerminal ? nil : paths[row.responsible] ?? nil)
            let name = appPath.map { String($0.split(separator: "/").last?.dropLast(4) ?? "") } ?? row.name
            let id = "\(row.owner) \(appPath ?? name)"
            // A process that is new since the last look has spent all of its time in between.
            let spent = seconds > 0 ? max(row.processorTime - (before[row.pid] ?? (before.isEmpty ? row.processorTime : 0)), 0) : 0
            let share = seconds > 0 ? min(spent / seconds / Double(cores), 1) : 0
            if var known = found[id] {
                known.processor += share
                known.memory += row.memory
                known.processes += 1
                found[id] = known
            } else {
                found[id] = Consumer(id: id, name: name, appPath: appPath, owner: owner(row.owner, me: me), processor: share, memory: row.memory)
            }
        }
        return Array(found.values)
    }

    /// People have numbers from 501 on. Below are the services of macOS.
    private static func owner(_ id: UInt32, me: UInt32) -> Consumer.Owner { id == me ? .me : id >= 501 ? .anotherAccount : .system }
}
