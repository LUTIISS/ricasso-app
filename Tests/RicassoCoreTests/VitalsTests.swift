import Foundation
@testable import RicassoCore
import RicassoStandIns
import Testing

@Suite struct CounterTests {
    let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func `a speed is the difference between two looks`() {
        let before = Counters(date: start, busyTicks: 100, allTicks: 1000, traffic: ["en0": .init(received: 5000, sent: 0), "en8": .init(received: 100, sent: 7)], read: 10, written: 0)
        let now = Counters(date: start + 2, busyTicks: 150, allTicks: 1200, traffic: ["en0": .init(received: 9000, sent: 1000), "en8": .init(received: 300, sent: 7)], read: 10, written: 4)
        #expect(now.processor(since: before) == 0.25)
        #expect(now.network(since: before) == .init(incoming: 2100, outgoing: 500))
        #expect(now.disk(since: before) == .init(incoming: 0, outgoing: 2))
    }

    @Test func `an unplugged disk is not a negative speed`() {
        #expect(Counters(date: start + 2, read: 0).disk(since: Counters(date: start, read: 500)) == .still)
    }

    @Test func `traffic is not lost when the counter of macOS starts anew`() {
        let full: UInt64 = 1 << 32
        func speed(_ before: UInt64, _ now: UInt64) -> Double {
            Counters(date: start + 2, traffic: ["en0": .init(received: now, sent: 0)]).network(since: Counters(date: start, traffic: ["en0": .init(received: before, sent: 0)])).incoming
        }
        #expect(speed(full - 1000, 5000) == 3000)
        // Switched off and on again: starting from nothing is not traffic.
        #expect(speed(1_500_000_000, 100) == 0)
        // The whole number, on a macOS that tells it.
        #expect(speed(full + 10, full + 30) == 10)
    }

    @Test func `an interface that has just appeared does not make a peak`() {
        let before = Counters(date: start, traffic: ["en0": .init(received: 10, sent: 10)])
        let now = Counters(date: start + 2, traffic: ["en0": .init(received: 30, sent: 10), "en8": .init(received: 3_000_000_000, sent: 5)])
        #expect(now.network(since: before) == .init(incoming: 10, outgoing: 0))
    }

    @Test func `two looks at the same moment do not divide by zero`() {
        let look = Counters(date: start, allTicks: 5)
        #expect(look.processor(since: look) == 0)
        #expect(look.network(since: look) == .still)
    }
}

@Suite struct MonitorTests {
    let vitals = StandInVitals()

    @Test func `the last five minutes are kept, and no more`() {
        let monitor = Monitor(source: vitals)
        for _ in 0..<(Monitor.capacity + 20) { monitor.look() }
        monitor.isWatched = true
        #expect(monitor.samples.count == Monitor.capacity)
        #expect(Double(Monitor.capacity) * Monitor.interval == 300)
    }

    @Test func `a night of sleep is not one long quiet moment on the graph`() {
        let monitor = Monitor(source: vitals)
        monitor.isWatched = true
        monitor.look()
        vitals.step = 8 * 3600
        monitor.look()
        #expect(monitor.samples.count == 1)
        vitals.step = 2
        monitor.look()
        #expect(monitor.samples.count == 2)
    }

    @Test func `the thermometers rest while nobody is looking`() {
        let monitor = Monitor(source: vitals)
        monitor.look()
        #expect(vitals.temperatureReadings == 0)
        // And answer with the first glance, not with the next look.
        monitor.isWatched = true
        #expect(monitor.temperature == 54)
        monitor.look()
        #expect(vitals.temperatureReadings == 2)
        monitor.isWatched = false
        monitor.look()
        #expect(vitals.temperatureReadings == 2)
    }

    @Test func `two looks in a row do not make a peak out of one busy moment`() {
        let monitor = Monitor(source: vitals)
        monitor.isWatched = true
        monitor.look()
        vitals.step = 0.03
        monitor.look()
        #expect(monitor.samples.count == 1)
        vitals.step = 2
        monitor.look()
        #expect(monitor.samples.count == 2)
        // The short look was not lost: the next one measures from the look before it.
        #expect(monitor.samples[1].network.incoming < 6_000_000)
    }

    @Test func `a closed panel does not redraw its graphs, an opened one has them all`() {
        let monitor = Monitor(source: vitals)
        for _ in 0..<5 { monitor.look() }
        #expect(monitor.samples.isEmpty)
        monitor.isWatched = true
        #expect(monitor.samples.count == 5)
        monitor.isWatched = false
        monitor.look()
        #expect(monitor.samples.count == 5)
    }

    @Test func `the share of memory never leaves the scale`() {
        func memory(_ apps: Int64, of total: Int64) -> Vitals.Memory { .init(total: total, apps: apps, wired: 0, compressed: 0, swap: 0, pressure: .normal) }
        #expect(memory(12, of: 24).share == 0.5)
        #expect(memory(30, of: 24).share == 1)
        #expect(memory(1, of: 0).share == 0)
    }
}

@Suite struct AmountTests {
    @Test(arguments: [(0, "0 Б"), (512, "512 Б"), (1024, "1 КБ"), (1_288_490_189, "1,2 ГБ"), (25_769_803_776, "24 ГБ"), (1_073_741_823, "1 ГБ")] as [(Int64, String)])
    func `memory is counted the way macOS counts it`(bytes: Int64, words: String) { #expect(bytes.memoryWords == words) }

    @Test(arguments: [(4_100, "4,1 КБ"), (184_000_000, "184 МБ"), (5_480_000_000, "5,5 ГБ"), (999_999_999, "1 ГБ"), (494_384_795_648, "494 ГБ")] as [(Int64, String)])
    func `files are counted the way Finder counts them`(bytes: Int64, words: String) { #expect(bytes.fileWords == words) }

    @Test func `a speed has its own units`() {
        #expect(0.0.speedWords == "0 Б/с")
        #expect(7_240_000.0.speedWords == "7,2 МБ/с")
    }
}

@Suite struct BatteryTests {
    func report(full: Int = 5635, design: Int = 6249, cycles: Int = 87, level: Int = 80, charging: Bool = false, plugged: Bool = false, minutes: Int? = nil) -> BatteryReport {
        BatteryReport(level: level, isCharging: charging, isPluggedIn: plugged, charge: 4421, fullCharge: full, designCharge: design, cycles: cycles, volts: 12, amperes: -1.5, minutesLeft: minutes)
    }

    @Test func `health is what is left of the new battery`() {
        #expect(abs(report().health - 0.9017) < 0.001)
        // A fresh battery holds more than promised.
        #expect(report(full: 6500).health == 1)
        #expect(report(design: 0).health == 0)
        #expect(report().batteryWatts == -18)
    }

    @Test(arguments: [(6200, 5, BatteryReport.Condition.fresh), (5635, 87, .normal), (4900, 400, .worn), (5900, 1000, .worn)])
    func `a worn battery is called worn`(full: Int, cycles: Int, condition: BatteryReport.Condition) { #expect(report(full: full, cycles: cycles).condition == condition) }

    @Test func `whether the battery is worn is decided by the number Apple goes by`() {
        // Measured 78 percent, and macOS still says 85: the battery is not worn, whatever we measure.
        var battery = report(full: 4874)
        #expect(battery.condition == .worn)
        battery.verdict = .init(capacity: 0.85)
        #expect(battery.condition == .normal)
        battery.verdict = .init(capacity: 0.85, needsService: true)
        #expect(battery.condition == .worn)
    }

    @Test func `macOS is asked for its verdict once in an hour, and the page does not wait for it`() throws {
        var (now, answers) = (noon, [(BatteryReport.Verdict?) -> Void]())
        let gauges = Gauges(battery: { report() }, verdict: { answers.append($0) }, now: { now })
        #expect(gauges.battery?.verdict == nil)
        gauges.refresh()
        #expect(answers.count == 1)
        answers[0](.init(capacity: 0.95))
        #expect(gauges.battery?.verdict?.capacity == 0.95)
        now += Gauges.verdictLife
        gauges.refresh()
        #expect(answers.count == 2)
        // The old verdict stays until the new one is there.
        #expect(gauges.battery?.verdict?.capacity == 0.95)
    }

    @Test func `what is going on is said in one line`() {
        #expect(report(minutes: 135).words == "хватит на 2 ч 15 мин")
        #expect(report(minutes: 120).words == "хватит на 2 ч")
        #expect(report().words == "работает от батареи")
        #expect(report(charging: true, plugged: true, minutes: 48).words == "заряжается, полная через 48 мин")
        #expect(report(plugged: true).words == "питание от сети, не заряжается")
        #expect(report(level: 100, plugged: true).words == "полная, питание от сети")
    }

    // MARK: Diary

    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    let noon = Date(timeIntervalSince1970: 1_798_027_200)

    @Test func `the diary has one line a day, the last look counts`() {
        var saved: [[BatteryLog.Entry]] = []
        let log = BatteryLog(calendar: calendar) { saved.append($0) }
        log.note(report(full: 5700), at: noon)
        log.note(report(full: 5650), at: noon + 3600)
        #expect(log.entries.map(\.fullCharge) == [5650])
        log.note(report(full: 5640), at: noon + 86_400)
        #expect(log.entries.map(\.fullCharge) == [5650, 5640])
        #expect(saved.count == 3)
        // Nothing new, nothing to write.
        log.note(report(full: 5640), at: noon + 86_400 + 60)
        #expect(saved.count == 3)
    }

    @Test func `a clock that was set back does not rewrite the past`() {
        let log = BatteryLog(calendar: calendar)
        for day in 0..<5 { log.note(report(full: 5700 - day), at: noon + 86_400 * Double(day)) }
        log.note(report(full: 5000), at: noon + 86_400)
        #expect(log.entries.map(\.fullCharge) == [5700, 5699, 5698, 5697, 5696])
    }

    @Test func `one look with the clock ahead does not stop the diary`() {
        let log = BatteryLog(calendar: calendar)
        for day in 0..<5 { log.note(report(full: 5700 - day), at: noon + 86_400 * Double(day)) }
        log.note(report(full: 5000), at: noon + 86_400 * 400)
        log.note(report(full: 5690), at: noon + 86_400 * 5)
        #expect(log.entries.map(\.fullCharge) == [5700, 5699, 5698, 5697, 5696, 5690])
        // Even when it was the very first look.
        let fresh = BatteryLog(calendar: calendar)
        fresh.note(report(full: 5000), at: noon + 86_400 * 400)
        fresh.note(report(full: 5690), at: noon)
        #expect(fresh.entries.map(\.fullCharge) == [5690])
    }

    @Test func `a Mac that wakes up in 2001 keeps its diary`() {
        let log = BatteryLog(calendar: calendar)
        for day in 0..<30 { log.note(report(full: 5700 - day), at: noon + 86_400 * Double(day)) }
        log.note(report(full: 5000), at: Date(timeIntervalSinceReferenceDate: 60))
        #expect(log.entries.count == 30)
    }

    @Test func `a reading without numbers does not get into the diary`() {
        let log = BatteryLog(calendar: calendar)
        log.note(report(full: 0), at: noon)
        log.note(report(design: 0), at: noon)
        #expect(log.entries.isEmpty)
    }

    @Test func `the gauges keep the diary by themselves`() {
        var now = noon
        let log = BatteryLog(calendar: calendar)
        let gauges = Gauges(battery: { report() }, disk: { $0(Volume(name: "Диск", total: 1000, free: 250)) }, log: log, now: { now })
        #expect(gauges.battery?.cycles == 87)
        #expect(gauges.disk?.share == 0.75)
        now += 86_400
        gauges.refresh()
        #expect(log.entries.count == 2)
    }

    @Test func `the free space appears when macOS has counted it`() {
        var answers: [(Volume?) -> Void] = []
        let gauges = Gauges(disk: { answers.append($0) })
        #expect(gauges.disk == nil)
        answers[0](Volume(name: "Диск", total: 1000, free: 250))
        #expect(gauges.disk?.free == 250)
    }

    @Test func `a Mac without a battery has no diary either`() {
        let gauges = Gauges()
        #expect(gauges.battery == nil)
        #expect(gauges.log.entries.isEmpty)
    }
}
