import Foundation

/// The thermometers inside the Mac.
///
/// Apple silicon keeps them behind the HID system, and the functions that read them are not in the public headers. They
/// are looked up by name, so a macOS without them costs the app one number on the screen and nothing else.
public nonisolated final class Sensors: @unchecked Sendable {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatching = @convention(c) (CFTypeRef, CFDictionary) -> Int32
    private typealias CopyServices = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyProperty = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEvent = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias FloatValue = @convention(c) (CFTypeRef, Int32) -> Double

    private let copyEvent: CopyEvent
    private let floatValue: FloatValue
    /// Without the client its services stop answering.
    private let client: CFTypeRef
    private let chip: [CFTypeRef]
    private let battery: [CFTypeRef]
    /// The chip is read in the background, the battery is not, and the client is one.
    private let lock = NSLock()

    private static let temperatureEvent: Int64 = 15

    public init?() {
        guard let create = Self.function("IOHIDEventSystemClientCreate", as: Create.self),
              let setMatching = Self.function("IOHIDEventSystemClientSetMatching", as: SetMatching.self),
              let copyServices = Self.function("IOHIDEventSystemClientCopyServices", as: CopyServices.self),
              let copyProperty = Self.function("IOHIDServiceClientCopyProperty", as: CopyProperty.self),
              let copyEvent = Self.function("IOHIDServiceClientCopyEvent", as: CopyEvent.self),
              let floatValue = Self.function("IOHIDEventGetFloatValue", as: FloatValue.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        self.copyEvent = copyEvent
        self.floatValue = floatValue
        self.client = client
        // Apple's own usage page, and the thermometers on it.
        _ = setMatching(client, ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5] as CFDictionary)
        let services = copyServices(client)?.takeRetainedValue() as? [CFTypeRef] ?? []
        let named = services.map { ($0, copyProperty($0, "Product" as CFString)?.takeRetainedValue() as? String ?? "") }
        chip = Self.firstOfEach(named.filter { Self.isChip($0.1) })
        battery = Self.firstOfEach(named.filter { $0.1 == "gas gauge battery" })
        if chip.isEmpty, battery.isEmpty { return nil }
    }

    /// The hottest spot of the chip, in degrees Celsius.
    public func chipTemperature() -> Double? { lock.withLock { chip.compactMap(read).max() } }
    public func batteryTemperature() -> Double? { lock.withLock { battery.compactMap(read).max() } }

    static func isChip(_ name: String) -> Bool { name.hasPrefix("PMU tdie") || name.hasPrefix("pACC MTR") || name.hasPrefix("eACC MTR") }

    /// A sensor that is not wired up answers with nonsense such as −9201.
    static func isPlausible(_ degrees: Double) -> Bool { degrees > 0 && degrees < 130 }

    /// The same thermometer is listed several times, and every reading is a trip to the driver.
    private static func firstOfEach(_ named: [(CFTypeRef, String)]) -> [CFTypeRef] {
        var seen: Set<String> = []
        return named.filter { seen.insert($0.1).inserted }.map(\.0)
    }

    private func read(_ service: CFTypeRef) -> Double? {
        guard let event = copyEvent(service, Self.temperatureEvent, 0, 0)?.takeRetainedValue() else { return nil }
        let degrees = floatValue(event, Int32(Self.temperatureEvent << 16))
        return Self.isPlausible(degrees) ? degrees : nil
    }

    private static func function<Function>(_ name: String, as type: Function.Type) -> Function? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
}
