import Darwin
import Foundation
import RicassoCore
@testable import RicassoSystem
import Testing

/// Reads this very Mac. Nothing is changed.
@Suite struct SystemVitalsTests {
    let vitals = SystemVitals(sensors: nil)

    @Test func `the counters of a living Mac only grow`() async throws {
        let first = vitals.counters()
        var second = first
        // macOS gives the same numbers again when it is asked too often.
        for _ in 0..<20 where second.allTicks == first.allTicks {
            try await Task.sleep(for: .milliseconds(200))
            second = vitals.counters()
        }
        #expect(second.allTicks > first.allTicks)
        #expect(second.busyTicks >= first.busyTicks)
        #expect((0...1).contains(second.processor(since: first)))
        #expect(second.read >= first.read && second.read > 0)
    }

    @Test func `memory adds up to what is in the Mac`() {
        let memory = vitals.memory()
        #expect(memory.total == Int64(ProcessInfo.processInfo.physicalMemory))
        #expect(memory.apps > 0 && memory.wired > 0)
        #expect(memory.used < memory.total * 11 / 10)
    }

    @Test func `the temperature comes later and does not hold up the panel`() async {
        let vitals = SystemVitals(sensors: Sensors())
        var answer: Double??
        vitals.readTemperature { answer = $0 }
        #expect(answer == nil)
        for _ in 0..<100 where answer == nil { try? await Task.sleep(for: .milliseconds(10)) }
        // A Mac without readable thermometers answers "nothing", but it answers.
        #expect(answer != nil)
        if let degrees = answer ?? nil { #expect(Sensors.isPlausible(degrees)) }
    }

    @Test func `every network interface is counted on its own`() {
        let traffic = vitals.counters().traffic
        #expect(traffic.keys.allSatisfy(SystemVitals.isWayOut))
        #expect(!traffic.isEmpty)
        // The names are the ones the rest of macOS uses.
        #expect(traffic.keys.allSatisfy { if_nametoindex($0) > 0 })
    }

    @Test func `the startup disk is found and has some space taken`() throws {
        let disk = try #require(SystemVitals.startupDisk())
        #expect(!disk.name.isEmpty)
        #expect(disk.total > 10_000_000_000)
        #expect((0...1).contains(disk.share))
    }

    @Test func `the graphics load is a share or nothing`() {
        if let load = vitals.graphics() { #expect((0...1).contains(load)) }
    }

    @Test(arguments: [("en0", true), ("en12", true), ("pdp_ip0", true), ("lo0", false), ("utun4", false), ("awdl0", false), ("bridge0", false), ("", false), ("en", false)])
    func `traffic through a VPN is not counted twice`(name: String, counts: Bool) { #expect(SystemVitals.isWayOut(name) == counts) }

    @Test func `a thermometer that is not wired up is not believed`() {
        #expect(Sensors.isPlausible(54.3))
        #expect(!Sensors.isPlausible(-9201.1))
        #expect(!Sensors.isPlausible(0))
        #expect(Sensors.isChip("PMU tdie12"))
        #expect(!Sensors.isChip("PMU tdev3"))
        #expect(!Sensors.isChip("gas gauge battery"))
    }
}

@Suite struct BatteryGaugeTests {
    /// The registry of a MacBook Pro with M4 Pro, on the charger and held at 80 percent.
    func registry() -> [String: Any] {
        [
            "BatteryInstalled": true, "ExternalConnected": true, "IsCharging": false, "CurrentCapacity": 80, "MaxCapacity": 100, "CycleCount": 87, "DesignCycleCount9C": 1000,
            "Voltage": 12403, "Amperage": 0, "InstantAmperage": 0, "AvgTimeToEmpty": 6981, "AvgTimeToFull": 65535,
            "BatteryData": ["DesignCapacity": 6249, "AppleRawMaxCapacity": 5635, "AppleRawCurrentCapacity": 4421] as [String: Any],
            "AdapterDetails": ["Watts": 100, "AdapterVoltage": 20000, "Description": "pd charger"] as [String: Any], "PowerTelemetryData": ["SystemLoad": 72982] as [String: Any],
        ]
    }

    @Test func `the registry turns into a report`() throws {
        let report = try #require(BatteryGauge.report(from: registry(), celsius: 33.6))
        #expect(report == BatteryReport(
            level: 80, isCharging: false, isPluggedIn: true, charge: 4421, fullCharge: 5635, designCharge: 6249, cycles: 87, celsius: 33.6, volts: 12.403,
            amperes: 0, minutesLeft: nil, adapter: .init(watts: 100, volts: 20, name: "pd charger"), systemWatts: 72.982
        ))
    }

    @Test func `the verdict of macOS is read from its own report`() {
        func json(_ health: String, _ capacity: String) -> String {
            """
            {"SPPowerDataType": [{"_name": "spbattery_information", "sppower_battery_health_info": {"sppower_battery_cycle_count": 87,
            "sppower_battery_health": "\(health)", "sppower_battery_health_maximum_capacity": "\(capacity)"}}, {"_name": "sppower_information"}]}
            """
        }
        #expect(BatteryGauge.verdict(from: json("Good", "95%")) == .init(capacity: 0.95))
        #expect(BatteryGauge.verdict(from: json("Check Battery", "71 %")) == .init(capacity: 0.71, needsService: true))
        #expect(BatteryGauge.verdict(from: "{}") == nil)
        #expect(BatteryGauge.verdict(from: "") == nil)
    }

    @Test func `a current that flows out is negative, although the registry calls it enormous`() throws {
        var registry = registry()
        registry["ExternalConnected"] = false
        registry["InstantAmperage"] = NSNumber(value: UInt64(bitPattern: -1500))
        let report = try #require(BatteryGauge.report(from: registry))
        #expect(report.amperes == -1.5)
        #expect(report.batteryWatts < 0)
        #expect(report.adapter == nil)
        // 6981 minutes is five days: macOS is still guessing.
        #expect(report.minutesLeft == nil)
        registry["AvgTimeToEmpty"] = 215
        #expect(BatteryGauge.report(from: registry)?.minutesLeft == 215)
    }

    @Test func `an older Mac counts the charge in other units`() {
        var registry = registry()
        registry["CurrentCapacity"] = 3000
        registry["MaxCapacity"] = 4000
        registry["Temperature"] = 3060
        let report = BatteryGauge.report(from: registry)
        #expect(report?.level == 75)
        #expect(report?.celsius == 30.6)
    }

    @Test func `no battery, no report`() {
        #expect(BatteryGauge.report(from: [:]) == nil)
        var registry = registry()
        registry["BatteryInstalled"] = false
        #expect(BatteryGauge.report(from: registry) == nil)
    }
}
