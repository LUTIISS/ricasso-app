import Darwin
import Foundation
import IOKit
import RicassoCore

/// The load of this Mac, from the same counters that Activity Monitor reads.
public final class SystemVitals: VitalsReading {
    private let sensors: Sensors?

    public init(sensors: Sensors? = Sensors()) {
        self.sensors = sensors
    }

    public func counters() -> Counters {
        let ticks = Self.processorTicks()
        let disk = Self.diskBytes()
        return Counters(date: .now, busyTicks: ticks.busy, allTicks: ticks.all, traffic: Self.traffic(), read: disk.read, written: disk.written)
    }

    /// A dozen thermometers take ten milliseconds, too long for the main thread.
    public func readTemperature(_ answer: @escaping (Double?) -> Void) {
        let sensors = sensors
        Task { answer(await Task.detached(priority: .userInitiated) { sensors?.chipTemperature() }.value) }
    }

    // MARK: Processor and graphics

    private static func processorTicks() -> (busy: UInt64, all: UInt64) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        let (user, system, idle, nice) = info.cpu_ticks
        let busy = UInt64(user) + UInt64(system) + UInt64(nice)
        return (busy, busy + UInt64(idle))
    }

    public func graphics() -> Double? {
        Registry.entries(of: "IOAccelerator").compactMap { gpu in
            guard let statistics = gpu.property("PerformanceStatistics") as? [String: Any], let share = statistics["Device Utilization %"] as? Int else { return nil }
            return min(Double(share) / 100, 1)
        }.max()
    }

    // MARK: Memory

    public func memory() -> Vitals.Memory {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(Self.host, HOST_VM_INFO64, $0, &count) }
        }
        let page = result == KERN_SUCCESS ? Int64(getpagesize()) : 0
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        return Vitals.Memory(
            total: Int64(ProcessInfo.processInfo.physicalMemory),
            // The same sum as "App Memory" in Activity Monitor: what apps hold and macOS cannot simply drop.
            apps: max(Int64(info.internal_page_count) - Int64(info.purgeable_count), 0) * page,
            wired: Int64(info.wire_count) * page, compressed: Int64(info.compressor_page_count) * page, swap: Int64(swap.xsu_used),
            pressure: Vitals.Pressure(rawValue: Int(Self.number("kern.memorystatus_vm_pressure_level") ?? 1)) ?? .normal
        )
    }

    private static func number(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.stride
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }

    // MARK: Network

    private static func traffic() -> [String: Counters.Traffic] {
        var query = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&query, u_int(query.count), nil, &length, nil, 0) == 0, length > 0 else { return [:] }
        // An interface may appear between the two calls.
        length += 4096
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&query, u_int(query.count), &buffer, &length, nil, 0) == 0 else { return [:] }
        var traffic: [String: Counters.Traffic] = [:]
        buffer.withUnsafeBytes { bytes in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let name = interfaceName(in: bytes, at: offset + MemoryLayout<if_msghdr2>.size)
                    if isWayOut(name) { traffic[name] = .init(received: message.ifm_data.ifi_ibytes, sent: message.ifm_data.ifi_obytes) }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return traffic
    }

    /// The name comes along with the numbers, in the address after them. Asking `if_indextoname` instead would make macOS go
    /// through all interfaces again, for every single one of them.
    private static func interfaceName(in bytes: UnsafeRawBufferPointer, at offset: Int) -> String {
        guard let length = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_nlen), let start = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data),
              offset + start <= bytes.count, offset + start + Int(bytes[offset + length]) <= bytes.count else { return "" }
        return String(decoding: bytes[(offset + start)..<(offset + start + Int(bytes[offset + length]))], as: UTF8.self)
    }

    /// Wi-Fi, cables and phones. A VPN tunnel is left out: the same bytes go through it and then through Wi-Fi.
    nonisolated static func isWayOut(_ name: String) -> Bool {
        (name.hasPrefix("en") || name.hasPrefix("pdp_ip")) && name.last?.isNumber == true
    }

    // MARK: Disk

    private static func diskBytes() -> (read: UInt64, written: UInt64) {
        var read: UInt64 = 0
        var written: UInt64 = 0
        for driver in Registry.entries(of: "IOBlockStorageDriver") {
            // An opened disk image has a driver of its own, and the same bytes go through the real disk once more.
            let connection = driver.inheritedProperty("Protocol Characteristics") as? [String: Any]
            guard connection?["Physical Interconnect"] as? String != "Virtual Interface", let statistics = driver.property("Statistics") as? [String: Any] else { continue }
            read += (statistics["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            written += (statistics["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return (read, written)
    }

    /// Free space the way Finder counts it: together with what macOS clears by itself when it is needed. Not for the main
    /// thread: macOS may think about it for a fifth of a second.
    public nonisolated static func startupDisk() -> Volume? {
        // Asked for anew every time: a URL remembers its answers.
        let root = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? root.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return Volume(name: values.volumeLocalizedName ?? L("Диск", "Disk"), total: Int64(total), free: free)
    }

    /// Asked for once: every call would hand out one more right to the same port.
    private static let host = mach_host_self()
}

/// The registry of devices that the kernel keeps.
nonisolated enum Registry {
    final class Entry {
        let service: io_registry_entry_t

        init(service: io_registry_entry_t) { self.service = service }

        deinit { IOObjectRelease(service) }

        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }

        /// Of the entry or of whatever it hangs on.
        func inheritedProperty(_ key: String) -> Any? {
            IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
        }

        var properties: [String: Any] {
            var all: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &all, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return [:] }
            return all?.takeRetainedValue() as? [String: Any] ?? [:]
        }
    }

    static func entries(of name: String) -> [Entry] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [Entry] = []
        while case let service = IOIteratorNext(iterator), service != 0 { found.append(Entry(service: service)) }
        return found
    }
}
