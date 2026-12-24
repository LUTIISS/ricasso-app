import Foundation

/// How busy the Mac is at one moment.
public nonisolated struct Vitals: Equatable, Sendable {
    public struct Memory: Equatable, Sendable {
        public var total: Int64
        /// What apps hold, what the system holds, and what was squeezed to make room.
        public var apps: Int64
        public var wired: Int64
        public var compressed: Int64
        public var swap: Int64
        /// macOS itself says when memory is short. The share of used memory does not: macOS likes to keep it full.
        public var pressure: Pressure

        public init(total: Int64, apps: Int64, wired: Int64, compressed: Int64, swap: Int64, pressure: Pressure) {
            (self.total, self.apps, self.wired, self.compressed, self.swap, self.pressure) = (total, apps, wired, compressed, swap, pressure)
        }

        public var used: Int64 { apps + wired + compressed }
        public var share: Double { total > 0 ? min(Double(used) / Double(total), 1) : 0 }
    }

    public enum Pressure: Int, Sendable {
        case normal = 1, warning = 2, critical = 4
    }

    /// Bytes per second.
    public struct Flow: Equatable, Sendable {
        public var incoming: Double
        public var outgoing: Double

        public init(incoming: Double, outgoing: Double) {
            (self.incoming, self.outgoing) = (incoming, outgoing)
        }

        public static let still = Flow(incoming: 0, outgoing: 0)
    }

    /// From 0 to 1, all cores together.
    public var processor: Double
    public var graphics: Double?
    public var memory: Memory
    public var network: Flow
    public var disk: Flow

    public init(processor: Double, graphics: Double?, memory: Memory, network: Flow = .still, disk: Flow = .still) {
        self.processor = processor
        self.graphics = graphics
        self.memory = memory
        self.network = network
        self.disk = disk
    }
}

/// Counters that only grow: ticks, bytes. A speed is the difference between two looks at them.
public nonisolated struct Counters: Equatable, Sendable {
    /// What went through one network interface.
    public struct Traffic: Equatable, Sendable {
        public var received: UInt64
        public var sent: UInt64

        public init(received: UInt64, sent: UInt64) { (self.received, self.sent) = (received, sent) }
    }

    public var date: Date
    public var busyTicks: UInt64
    public var allTicks: UInt64
    /// By the name of the interface: each of them counts for itself, and starts anew when it likes.
    public var traffic: [String: Traffic]
    public var read: UInt64
    public var written: UInt64

    public init(date: Date, busyTicks: UInt64 = 0, allTicks: UInt64 = 0, traffic: [String: Traffic] = [:], read: UInt64 = 0, written: UInt64 = 0) {
        self.date = date
        self.busyTicks = busyTicks
        self.allTicks = allTicks
        self.traffic = traffic
        self.read = read
        self.written = written
    }

    /// Between the previous look and this one.
    public func processor(since before: Counters) -> Double {
        let all = Self.growth(allTicks, before.allTicks)
        return all > 0 ? min(Double(Self.growth(busyTicks, before.busyTicks)) / Double(all), 1) : 0
    }

    public func network(since before: Counters) -> Vitals.Flow {
        // An interface that has just appeared brings along everything since it was switched on. That is not news.
        let pairs = traffic.compactMap { name, now in before.traffic[name].map { (now, $0) } }
        return flow(since: before, pairs.reduce(0) { $0 + Self.wrapped($1.0.received, $1.1.received) }, pairs.reduce(0) { $0 + Self.wrapped($1.0.sent, $1.1.sent) })
    }

    public func disk(since before: Counters) -> Vitals.Flow { flow(since: before, Self.growth(read, before.read), Self.growth(written, before.written)) }

    private func flow(since before: Counters, _ incoming: UInt64, _ outgoing: UInt64) -> Vitals.Flow {
        let seconds = date.timeIntervalSince(before.date)
        return seconds > 0 ? .init(incoming: Double(incoming) / seconds, outgoing: Double(outgoing) / seconds) : .still
    }

    /// macOS tells apps only the last 32 bits of these counters, so they start anew every four gigabytes. An interface that
    /// was switched off and on starts from nothing too, but from there a jump of many hundred megabytes would be needed.
    static func wrapped(_ now: UInt64, _ before: UInt64) -> UInt64 {
        if now >= before { return now - before }
        let span: UInt64 = 1 << 32
        guard before < span else { return 0 }
        let growth = now + span - before
        return growth < 600_000_000 ? growth : 0
    }

    /// A disk that was unplugged or a network that went away takes its count along. That is not a negative speed.
    private static func growth(_ now: UInt64, _ before: UInt64) -> UInt64 { now >= before ? now - before : 0 }
}

/// What the monitor needs from macOS.
public protocol VitalsReading: AnyObject {
    func counters() -> Counters
    func graphics() -> Double?
    func memory() -> Vitals.Memory
    /// Degrees Celsius of the hottest part of the chip. Takes its time and answers later.
    func readTemperature(_ answer: @escaping (Double?) -> Void)
}
