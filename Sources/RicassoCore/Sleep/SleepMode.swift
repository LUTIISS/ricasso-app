import Foundation

/// Three positions of one control. Each next position is stricter than the previous one.
public nonisolated enum SleepMode: String, CaseIterable, Codable, Sendable {
    /// macOS decides: the Mac sleeps when nobody uses it or when the lid is closed.
    case asUsual
    /// The Mac stays awake while the lid is open.
    case awake
    /// Nothing puts the Mac to sleep, not even a closed lid.
    case awakeLidClosed
}

/// What ends a session without a click.
public nonisolated enum SleepLimit: Equatable, Codable, Sendable {
    case none
    case date(Date)
    /// The session lives as long as this app is open.
    case app(AppReference)
}

/// What one run of the app leaves to the next when it brings itself up to date.
public nonisolated struct SleepSession: Equatable, Codable, Sendable {
    public let mode: SleepMode
    public let limit: SleepLimit
    public let left: Date

    /// A restart takes a second. Whoever comes back later than this expects a Mac that sleeps as usual.
    static let patience: TimeInterval = 60

    public init(mode: SleepMode, limit: SleepLimit, left: Date) {
        self.mode = mode
        self.limit = limit
        self.left = left
    }
}

public nonisolated struct AppReference: Hashable, Codable, Sendable {
    public let bundleID: String
    public let name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// Ready-made durations offered in the menu.
public nonisolated enum SleepDuration: Hashable, CaseIterable, Sendable {
    case halfAnHour, hour, twoHours, fourHours, untilMorning

    /// The morning starts at eight. After eight it means the next day.
    static let morningHour = 8

    public func end(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .halfAnHour: now.addingTimeInterval(30 * 60)
        case .hour: now.addingTimeInterval(3600)
        case .twoHours: now.addingTimeInterval(2 * 3600)
        case .fourHours: now.addingTimeInterval(4 * 3600)
        case .untilMorning:
            calendar.nextDate(after: now, matching: DateComponents(hour: Self.morningHour, minute: 0), matchingPolicy: .nextTime)
                ?? now.addingTimeInterval(12 * 3600)
        }
    }
}

/// Why a session ended on its own.
public nonisolated enum SleepEnding: Equatable, Sendable {
    case timeUp
    case appClosed(String)
    case batteryLow(Int)
    case tooHot
    /// Somebody else switched sleep back on.
    case returnedElsewhere
}

public nonisolated enum SleepProblem: Equatable, Sendable {
    /// Holding a closed Mac awake needs an administrator's consent, once.
    case needsPermission
    /// On battery and already below the floor from settings.
    case batteryBelowFloor(level: Int, floor: Int)
    case tooHot
    /// macOS refused, and this is what it said.
    case failed(String)

    /// The panel and the notices say the same words.
    public var words: String {
        switch self {
        case .needsPermission: L("Сон переключает только администратор. Пароль нужен один раз.", "Only an administrator may switch sleep. The password is needed once.")
        case .batteryBelowFloor(let level, let floor): L("Заряд \(level) %, а порог \(floor) %. Подключи питание или снизь порог.", "The charge is \(level)%, the limit is \(floor)%. Plug in, or lower the limit.")
        case .tooHot: L("Mac перегрет. С закрытой крышкой ему сейчас нельзя.", "The Mac is too hot to work with the lid closed.")
        case .failed(let reason): L("macOS не дал: \(reason)", "macOS refused: \(reason)")
        }
    }
}
