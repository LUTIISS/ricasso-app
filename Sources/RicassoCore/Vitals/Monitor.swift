import Foundation
import Observation

/// The last few minutes of the Mac, sample by sample.
@Observable
public final class Monitor {
    /// What the graphs show. Stands still while nobody is looking, and catches up at the first glance: a closed panel
    /// would otherwise lay out its graphs every two seconds.
    public private(set) var samples: [Vitals] = []
    public var latest: Vitals? { samples.last }
    /// Of the hottest part of the chip, while somebody is looking. The thermometers are slow to answer, and nobody draws a
    /// graph of them.
    public private(set) var temperature: Double?
    /// Somebody is looking.
    @ObservationIgnored public var isWatched = false {
        didSet {
            guard isWatched, !oldValue else { return }
            if samples != kept { samples = kept }
            readTemperature()
        }
    }

    /// Every look, whether somebody is watching or not.
    @ObservationIgnored public var onLook: (Vitals) -> Void = { _ in }

    @ObservationIgnored private let source: any VitalsReading
    @ObservationIgnored private var before: Counters?
    @ObservationIgnored private var kept: [Vitals] = []

    /// Seconds between two looks. Rare enough to cost nothing, often enough for a graph that is already there when the
    /// panel opens.
    public static let interval: TimeInterval = 2
    /// Between two looks closer than this almost nothing happens, and one busy moment would become a peak.
    static let shortest: TimeInterval = 1
    public static let capacity = 150

    public init(source: any VitalsReading) {
        self.source = source
        before = source.counters()
    }

    public func look() {
        let now = source.counters()
        guard let before else {
            self.before = now
            return
        }
        let gap = now.date.timeIntervalSince(before.date)
        if (0..<Self.shortest).contains(gap) { return }
        // After a long sleep the average of the whole night would look like one quiet moment.
        self.before = now
        guard gap > 0, gap < Self.interval * 5 else { return }
        kept.append(Vitals(
            processor: now.processor(since: before), graphics: source.graphics(), memory: source.memory(),
            network: now.network(since: before), disk: now.disk(since: before)
        ))
        if kept.count > Self.capacity { kept.removeFirst(kept.count - Self.capacity) }
        if isWatched {
            samples = kept
            readTemperature()
        }
        if let latest = kept.last { onLook(latest) }
    }

    private func readTemperature() {
        source.readTemperature { [weak self] degrees in
            if self?.temperature != degrees { self?.temperature = degrees }
        }
    }
}

extension Int64 {
    /// 18,2 ГБ. Memory is counted in powers of two, as everywhere in macOS.
    public nonisolated var memoryWords: String { Double(self).words(base: 1024) }
    /// Files and disks are counted in powers of ten, as in Finder.
    public nonisolated var fileWords: String { Double(self).words(base: 1000) }
}

extension Double {
    /// 7,2 МБ/с.
    public nonisolated var speedWords: String { words(base: 1000) + L("/с", "/s") }

    fileprivate nonisolated func words(base: Double) -> String {
        let units = Language.current == .russian ? ["Б", "КБ", "МБ", "ГБ", "ТБ"] : ["B", "KB", "MB", "GB", "TB"]
        var value = self
        var unit = 0
        while value >= base * 0.9995, unit < units.count - 1 {
            value /= base
            unit += 1
        }
        // One digit after the comma while the number is short, none for bytes.
        let digits = unit == 0 || value >= 99.95 ? 0 : 1
        let number = value.formatted(.number.precision(.fractionLength(0...digits)).locale(Language.current.locale).grouping(.never))
        return "\(number) \(units[unit])"
    }
}
