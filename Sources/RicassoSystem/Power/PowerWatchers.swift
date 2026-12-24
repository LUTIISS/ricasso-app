import Foundation
import IOKit.ps
import RicassoCore

/// The charge and whether the Mac runs on it. Silent on Macs without a battery.
@MainActor public final class BatteryWatcher {
    private var source: CFRunLoopSource?
    private let onChange: (Battery?) -> Void

    public init(onChange: @escaping (Battery?) -> Void) {
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let watcher = Unmanaged<BatteryWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.onChange(BatteryWatcher.read()) }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        onChange(Self.read())
    }

    isolated deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    public static func read() -> Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let charge = info[kIOPSCurrentCapacityKey] as? Int, let capacity = info[kIOPSMaxCapacityKey] as? Int, capacity > 0 else { continue }
            return Battery(level: charge * 100 / capacity, isDischarging: info[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue)
        }
        return nil
    }
}

/// Timers on the main run loop. They keep firing while a menu is open.
public final class MainScheduler: Scheduling {
    public init() {}

    public var now: Date { .now }

    public func schedule(at date: Date, _ action: @escaping @MainActor () -> Void) -> any ScheduledAction {
        let timer = Timer(fire: date, interval: 0, repeats: false) { _ in MainActor.assumeIsolated(action) }
        RunLoop.main.add(timer, forMode: .common)
        return Scheduled(timer: timer)
    }

    private final class Scheduled: ScheduledAction {
        let timer: Timer

        init(timer: Timer) { self.timer = timer }

        func cancel() { timer.invalidate() }
    }
}
