import Foundation
import Observation

public nonisolated struct Volume: Equatable, Sendable {
    public var name: String
    public var total: Int64
    /// What a new file could take, together with the space macOS clears by itself when it is needed.
    public var free: Int64

    public init(name: String, total: Int64, free: Int64) {
        (self.name, self.total, self.free) = (name, total, free)
    }

    public var share: Double { total > 0 ? min(max(1 - Double(free) / Double(total), 0), 1) : 0 }
}

/// What changes slowly: the battery and the disk. Looked at when somebody is looking, and once in a while for the log.
@Observable
public final class Gauges {
    /// Some answers take a while. They come later, and the interface does not wait.
    public typealias Reading<Value> = (@escaping (Value?) -> Void) -> Void

    public private(set) var battery: BatteryReport?
    public private(set) var disk: Volume?
    public let log: BatteryLog

    @ObservationIgnored private let readBattery: () -> BatteryReport?
    @ObservationIgnored private let readVerdict: Reading<BatteryReport.Verdict>
    @ObservationIgnored private let readDisk: Reading<Volume>
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var verdict: BatteryReport.Verdict?
    @ObservationIgnored private var askedForVerdict: Date?

    /// macOS revises its verdict once in days.
    static let verdictLife: TimeInterval = 3600

    public init(
        battery: @escaping () -> BatteryReport? = { nil }, verdict: @escaping Reading<BatteryReport.Verdict> = { $0(nil) }, disk: @escaping Reading<Volume> = { $0(nil) },
        log: BatteryLog = BatteryLog(), now: @escaping () -> Date = { .now }
    ) {
        readBattery = battery
        readVerdict = verdict
        readDisk = disk
        self.log = log
        self.now = now
        refresh()
    }

    public func refresh() {
        look()
        if let battery { log.note(battery, at: now()) }
        readDisk { [weak self] volume in
            if volume != self?.disk { self?.disk = volume }
        }
        guard battery != nil, askedForVerdict.map({ now().timeIntervalSince($0) >= Self.verdictLife }) ?? true else { return }
        askedForVerdict = now()
        readVerdict { [weak self] verdict in
            self?.verdict = verdict
            self?.look()
        }
    }

    private func look() {
        var report = readBattery()
        report?.verdict = verdict
        if report != battery { battery = report }
    }
}
