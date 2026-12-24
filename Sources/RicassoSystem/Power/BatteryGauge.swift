import Foundation
import RicassoCore

/// Reads everything the battery controller tells about itself.
public enum BatteryGauge {
    public static func read(sensors: Sensors?) -> BatteryReport? {
        guard let entry = Registry.entries(of: "AppleSmartBattery").first else { return nil }
        return report(from: entry.properties, celsius: sensors?.batteryTemperature())
    }

    /// What System Settings say. macOS works it out by a rule of its own and tells it only through this command.
    public static func readVerdict(_ answer: @escaping (BatteryReport.Verdict?) -> Void) {
        Task { answer(verdict(from: await Shell.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"]).output)) }
    }

    nonisolated static func verdict(from json: String) -> BatteryReport.Verdict? {
        guard let record = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let parts = record["SPPowerDataType"] as? [[String: Any]],
              let health = parts.lazy.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first,
              let percent = (health["sppower_battery_health_maximum_capacity"] as? String).flatMap({ Double($0.filter(\.isNumber)) }) else { return nil }
        let word = health["sppower_battery_health"] as? String
        return .init(capacity: percent / 100, needsService: word != nil && word != "Good")
    }

    nonisolated static func report(from properties: [String: Any], celsius: Double? = nil) -> BatteryReport? {
        guard properties["BatteryInstalled"] as? Bool != false else { return nil }
        let details = properties["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Int? { signed(properties[key] ?? details[key]) }
        guard let design = number("DesignCapacity"), design > 0, let full = number("AppleRawMaxCapacity") ?? number("FullChargeCapacity"), full > 0 else { return nil }

        let isPluggedIn = properties["ExternalConnected"] as? Bool ?? false
        let isCharging = properties["IsCharging"] as? Bool ?? false
        let adapter = properties["AdapterDetails"] as? [String: Any] ?? [:]
        let telemetry = properties["PowerTelemetryData"] as? [String: Any] ?? [:]
        // Percent on Apple silicon, milliampere-hours on an Intel Mac. The share of the maximum is right on both.
        let level = Double(number("CurrentCapacity") ?? 0) / Double(max(number("MaxCapacity") ?? 100, 1)) * 100
        return BatteryReport(
            level: min(Int(level.rounded()), 100), isCharging: isCharging, isPluggedIn: isPluggedIn, charge: number("AppleRawCurrentCapacity") ?? 0,
            fullCharge: full, designCharge: design, cycles: number("CycleCount") ?? 0,
            designCycles: number("DesignCycleCount9C") ?? 1000,
            celsius: celsius ?? number("Temperature").map { Double($0) / 100 }, volts: Double(number("Voltage") ?? 0) / 1000,
            amperes: Double(number("InstantAmperage") ?? number("Amperage") ?? 0) / 1000,
            minutesLeft: minutes(isCharging ? number("AvgTimeToFull") : isPluggedIn ? nil : number("AvgTimeToEmpty")),
            adapter: isPluggedIn ? signed(adapter["Watts"]).flatMap { watts in
                watts > 0 ? .init(watts: watts, volts: Double(signed(adapter["AdapterVoltage"]) ?? 0) / 1000, name: adapter["Name"] as? String ?? adapter["Description"] as? String) : nil
            } : nil,
            systemWatts: signed(telemetry["SystemLoad"]).flatMap { $0 > 0 ? Double($0) / 1000 : nil }
        )
    }

    /// A current that flows out is negative, and the registry stores it as a huge positive number.
    private nonisolated static func signed(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber else { return nil }
        return Int(truncatingIfNeeded: number.int64Value)
    }

    /// 65535 means "still thinking".
    private nonisolated static func minutes(_ value: Int?) -> Int? { value.flatMap { $0 > 0 && $0 < 6000 ? $0 : nil } }
}
