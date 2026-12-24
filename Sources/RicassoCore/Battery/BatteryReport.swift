import Foundation
import Observation

/// Everything the battery tells about itself.
public nonisolated struct BatteryReport: Equatable, Sendable {
    /// What macOS shows in the menu bar.
    public var level: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool
    /// Milliampere-hours: right now, when full, and when new.
    public var charge: Int
    public var fullCharge: Int
    public var designCharge: Int
    public var cycles: Int
    /// How many cycles Apple promises before the battery is considered worn.
    public var designCycles: Int
    public var celsius: Double?
    public var volts: Double
    /// Positive while charging, negative while the Mac lives on the battery.
    public var amperes: Double
    public var minutesLeft: Int?
    public var adapter: Adapter?
    /// What the whole Mac takes, in watts.
    public var systemWatts: Double?
    public var verdict: Verdict?

    /// What macOS itself thinks of the battery, the way System Settings show it. Its capacity is smoothed and a few percent
    /// above the measured one.
    public struct Verdict: Equatable, Sendable {
        public var capacity: Double
        public var needsService: Bool

        public init(capacity: Double, needsService: Bool = false) { (self.capacity, self.needsService) = (capacity, needsService) }
    }

    public struct Adapter: Equatable, Sendable {
        public var watts: Int
        public var volts: Double
        public var name: String?

        public init(watts: Int, volts: Double, name: String? = nil) {
            (self.watts, self.volts, self.name) = (watts, volts, name)
        }
    }

    public init(
        level: Int, isCharging: Bool, isPluggedIn: Bool, charge: Int, fullCharge: Int, designCharge: Int, cycles: Int, designCycles: Int = 1000,
        celsius: Double? = nil, volts: Double = 0, amperes: Double = 0, minutesLeft: Int? = nil, adapter: Adapter? = nil, systemWatts: Double? = nil,
        verdict: Verdict? = nil
    ) {
        self.level = level
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.charge = charge
        self.fullCharge = fullCharge
        self.designCharge = designCharge
        self.cycles = cycles
        self.designCycles = designCycles
        self.celsius = celsius
        self.volts = volts
        self.amperes = amperes
        self.minutesLeft = minutesLeft
        self.adapter = adapter
        self.systemWatts = systemWatts
        self.verdict = verdict
    }

    /// How much of the new battery is still there. A fresh one often holds more than promised, that still reads as 100 %.
    public var health: Double { designCharge > 0 ? min(Double(fullCharge) / Double(designCharge), 1) : 0 }
    public var batteryWatts: Double { volts * amperes }

    public enum Condition: Equatable, Sendable {
        case fresh, normal, worn
    }

    /// Apple replaces a battery under warranty below 80 %, and it is Apple's number that counts there.
    public var condition: Condition {
        if verdict?.needsService == true || (verdict?.capacity ?? health) < 0.8 || cycles >= designCycles { return .worn }
        return health >= 0.95 ? .fresh : .normal
    }

    /// One sentence about what is going on right now.
    public var words: String {
        if isCharging { return minutesLeft.map { L("заряжается, полная через \(Self.time($0))", "charging, full in \(Self.time($0))") } ?? L("заряжается", "charging") }
        if isPluggedIn { return level >= 100 ? L("полная, питание от сети", "full, plugged in") : L("питание от сети, не заряжается", "plugged in, not charging") }
        return minutesLeft.map { L("хватит на \(Self.time($0))", "\(Self.time($0)) left") } ?? L("работает от батареи", "on battery")
    }

    public static func time(_ minutes: Int) -> String {
        minutes < 60 ? L("\(minutes) мин", "\(minutes) min") : minutes % 60 == 0 ? L("\(minutes / 60) ч", "\(minutes / 60) h") : L("\(minutes / 60) ч \(minutes % 60) мин", "\(minutes / 60) h \(minutes % 60) min")
    }
}

/// The battery over the months: how the capacity goes down and the cycles go up.
@Observable
public final class BatteryLog {
    public nonisolated struct Entry: Codable, Equatable, Sendable {
        public var date: Date
        public var fullCharge: Int
        public var designCharge: Int
        public var cycles: Int

        public init(date: Date, fullCharge: Int, designCharge: Int, cycles: Int) {
            (self.date, self.fullCharge, self.designCharge, self.cycles) = (date, fullCharge, designCharge, cycles)
        }

        public var health: Double { designCharge > 0 ? min(Double(fullCharge) / Double(designCharge), 1) : 0 }
    }

    public private(set) var entries: [Entry]

    @ObservationIgnored private let save: ([Entry]) -> Void
    @ObservationIgnored private let calendar: Calendar

    /// Ten years, a day at a time.
    static let capacity = 3650

    public init(entries: [Entry] = [], calendar: Calendar = .current, save: @escaping ([Entry]) -> Void = { _ in }) {
        self.entries = entries
        self.calendar = calendar
        self.save = save
    }

    /// One entry a day. The capacity wanders by a few percent during the day, so the last look of the day counts.
    public func note(_ report: BatteryReport, at date: Date) {
        guard report.designCharge > 0, report.fullCharge > 0 else { return }
        if let last = entries.last, date < last.date, !calendar.isDate(last.date, inSameDayAs: date) {
            // One line ahead of all the others was written while the clock was wrong. Several of them mean that it is wrong now:
            // a Mac with an empty battery wakes up in 2001, and then the whole diary seems to lie ahead.
            guard entries.count(where: { $0.date > date }) == 1 else { return }
            entries.removeLast()
        }
        let entry = Entry(date: date, fullCharge: report.fullCharge, designCharge: report.designCharge, cycles: report.cycles)
        if let last = entries.last, calendar.isDate(last.date, inSameDayAs: date) {
            if last.fullCharge == entry.fullCharge, last.cycles == entry.cycles { return }
            entries[entries.count - 1] = entry
        } else {
            entries.append(entry)
        }
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        save(entries)
    }
}
