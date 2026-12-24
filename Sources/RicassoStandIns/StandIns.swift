import Foundation
import RicassoCore

/// Made-up versions of the macOS services. The tests and the pictures run on them: no real sound is touched, no real
/// clipboard is read, and the Mac sleeps as it did before.

public struct StandInError: LocalizedError {
    public let errorDescription: String?

    public init(_ text: String) { errorDescription = text }
}

/// One Mac, one switch, several accounts.
public final class StandInMac {
    public var isSleepDisabled = false
    fileprivate var accounts: [Weak] = []

    fileprivate struct Weak { weak var power: StandInPower? }

    public init() {}

    fileprivate func isLidHeld(exceptBy power: StandInPower) -> Bool {
        accounts.contains { $0.power !== power && $0.power?.held?.coversLid == true }
    }
}

public final class StandInPower: PowerControlling {
    private let mac: StandInMac
    public var hasLid = true
    public var isLidClosed = false
    public var isShutAway = false
    public var isLidHeldByOthers: Bool { mac.isLidHeld(exceptBy: self) }
    public var onChange: () -> Void = {}
    public var isSleepDisabled: Bool {
        get { mac.isSleepDisabled }
        set { mac.isSleepDisabled = newValue }
    }
    public var canDisableSleep = true
    public var isSwitchLeftByUs = false

    /// `nil` when idle sleep is allowed, otherwise whether the display is held too.
    public private(set) var held: IdleHold?
    public private(set) var switchLog: [Bool] = []
    public private(set) var sleepNowCount = 0
    public private(set) var permissionRequests = 0
    public private(set) var hasLeftSwitch = false

    public var switchError: (any Error)?
    public var holdError: (any Error)?
    public var permissionAnswer: Result<Void, any Error> = .success(())
    /// Runs in the middle of flipping the switch, while the keeper is waiting.
    public var duringSwitch: () async -> Void = {}

    public init(mac: StandInMac = StandInMac()) {
        self.mac = mac
        mac.accounts.append(.init(power: self))
    }

    public func holdIdleSleep(_ hold: IdleHold) throws {
        if let holdError { throw holdError }
        held = hold
    }

    public func releaseIdleSleep() { held = nil }

    public func setSleepDisabled(_ disabled: Bool) async throws {
        await duringSwitch()
        if let switchError { throw switchError }
        switchLog.append(disabled)
        isSleepDisabled = disabled
    }

    public func leaveSwitch() {
        hasLeftSwitch = true
        isSwitchLeftByUs = false
    }

    public func askForPermission() async throws {
        permissionRequests += 1
        try permissionAnswer.get()
        canDisableSleep = true
    }

    public func sleepNow() { sleepNowCount += 1 }
}

/// A clock that only moves when told to.
public final class StandInClock: Scheduling {
    public private(set) var now: Date
    private var pending: [Entry] = []

    public final class Entry: ScheduledAction {
        let date: Date
        let action: @MainActor () -> Void
        var isCancelled = false

        init(date: Date, action: @escaping @MainActor () -> Void) {
            self.date = date
            self.action = action
        }

        public func cancel() { isCancelled = true }
    }

    public init(now: Date = Date(timeIntervalSinceReferenceDate: 820_000_000)) { self.now = now }

    public func schedule(at date: Date, _ action: @escaping @MainActor () -> Void) -> any ScheduledAction {
        let entry = Entry(date: date, action: action)
        pending.append(entry)
        return entry
    }

    /// `firing: false` is a Mac that slept through its timers.
    public func advance(by interval: TimeInterval, firing: Bool = true) {
        now += interval
        guard firing else { return }
        fire { $0.date <= now }
    }

    /// Somebody set the clock back: the timers run out by real time, and the date on the clock is still far away.
    public func setBack(by interval: TimeInterval) {
        now -= interval
        fire { _ in true }
    }

    private func fire(_ isDue: (Entry) -> Bool) {
        let due = pending.filter { isDue($0) && !$0.isCancelled }
        pending.removeAll { isDue($0) || $0.isCancelled }
        due.forEach { if !$0.isCancelled { $0.action() } }
    }
}

public final class StandInSound: SoundSystem {
    public var apps: [SoundingApp] = []
    public var outputs: [SoundDevice] = []
    public var currentOutputID: String?
    public var outputVolume: Double? = 0.6
    public var isOutputMuted = false
    public var capturePermission: CapturePermission = .granted
    public var permissionAnswer: CapturePermission = .granted
    public var onChange: () -> Void = {}
    public var error: (any Error)?
    public private(set) var gains: [String: Float] = [:]
    public private(set) var isReleased = false
    public private(set) var restarts = 0
    /// What a fresh look finds. Core Audio does not announce everything by itself.
    public var unannounced: [SoundingApp]?

    public init() {}

    public func look() {
        if let unannounced { apps = unannounced }
        unannounced = nil
    }

    public func restart() {
        restarts += 1
        onChange()
    }

    public func selectOutput(_ id: String) throws {
        if let error { throw error }
        currentOutputID = id
    }

    public func setOutputVolume(_ volume: Double) throws {
        if let error { throw error }
        outputVolume = volume
    }

    public func setOutputMuted(_ isMuted: Bool) throws {
        if let error { throw error }
        isOutputMuted = isMuted
    }

    public func requestCapturePermission() async -> CapturePermission {
        capturePermission = permissionAnswer
        return permissionAnswer
    }

    public func setGain(_ gain: Float, for appID: String) throws {
        if let error { throw error }
        gains[appID] = gain == 1 ? nil : gain
    }

    public func releaseAll() {
        isReleased = true
        guard !gains.isEmpty else { return }
        gains = [:]
        // Taps that go change the list of devices, and macOS announces that.
        onChange()
    }
}

public final class StandInMicrophones: MicrophoneSystem {
    public var microphones: [Microphone] = []
    public var currentID: String?
    public var listeners: [Listener] = []
    public var isLidClosed = false
    public var outputSwitch: OutputSwitch?
    public var onChange: () -> Void = {}
    public var muted: Set<String> = []
    /// Microphones that switch themselves back on, as in some calls.
    public var stubborn: Set<String> = []
    public var selectError: (any Error)?
    /// Microphones that cannot be muted, whatever they say about themselves.
    public var disobedient: Set<String> = []
    public private(set) var selections: [String] = []
    public private(set) var muteAttempts = 0

    public init() {}

    public func select(_ id: String) throws {
        if let selectError { throw selectError }
        selections.append(id)
        currentID = id
    }

    public func isMuted(_ id: String) -> Bool { muted.contains(id) }

    public func setMuted(_ isMuted: Bool, _ id: String) throws {
        if isMuted { muteAttempts += 1 }
        if disobedient.contains(id) { throw StandInError("не вышло") }
        if isMuted, !stubborn.contains(id) { muted.insert(id) } else { muted.remove(id) }
    }

    /// A device appears and macOS switches to it, as it does with AirPods.
    public func connect(_ microphone: Microphone, takingOver: Bool = true) {
        microphones.append(microphone)
        if takingOver { currentID = microphone.id }
        onChange()
    }

    public func disconnect(_ id: String, fallingBackTo next: String?) {
        microphones.removeAll { $0.id == id }
        if currentID == id { currentID = next }
        onChange()
    }

    /// A person or another app chooses a microphone in System Settings.
    public func chooseElsewhere(_ id: String) {
        currentID = id
        onChange()
    }
}

public final class StandInClips: ClipStoring {
    public private(set) var clips: [Clip]
    public private(set) var contents: [Clip.ID: ClipContents]
    /// How many times something was written, and whether the disk still takes it.
    public private(set) var writes = 0
    /// How many times something was read back.
    public private(set) var reads = 0
    public var isFull = false
    public var onFailure: (Clip.ID) -> Void = { _ in }

    public init(clips: [Clip] = [], contents: [Clip.ID: ClipContents] = [:]) {
        self.clips = clips
        self.contents = contents
    }

    public func loadClips() -> [Clip] { clips }
    public func save(_ clips: [Clip]) { self.clips = clips }
    public func save(_ contents: ClipContents, for id: Clip.ID) {
        writes += 1
        if isFull { onFailure(id) } else { self.contents[id] = contents }
    }
    public func contents(for id: Clip.ID) -> ClipContents? {
        reads += 1
        return contents[id]
    }
    public func removeContents(for id: Clip.ID) { contents[id] = nil }
}

/// Settings that live in memory. A suite of real `UserDefaults` leaves a file in ~/Library/Preferences after every test.
public nonisolated final class StandInDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]

    public static func make() -> StandInDefaults { StandInDefaults(suiteName: nil)! }

    public override func object(forKey key: String) -> Any? { values[key] }
    public override func data(forKey key: String) -> Data? { values[key] as? Data }
    public override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    public override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    public override func set(_ value: Any?, forKey key: String) { values[key] = value }
    public override func set(_ value: Bool, forKey key: String) { values[key] = value }
    public override func removeObject(forKey key: String) { values[key] = nil }
}

/// A Mac that is busy in a believable way: waves with a few bursts, the same at every run.
public final class StandInVitals: VitalsReading {
    public var date = Date(timeIntervalSinceReferenceDate: 820_000_000)
    public var step: TimeInterval = 2
    /// From 0 to 1, by the number of the look.
    public var load: (Int) -> Double = { index in
        let x = Double(index)
        let burst = (index % 37) < 11 ? 0.38 * sin(Double(index % 37) / 11 * .pi) : 0
        return min(max(0.27 + 0.13 * sin(x / 5) + 0.08 * sin(x / 1.7) + burst, 0.03), 1)
    }
    public var pressure = Vitals.Pressure.normal
    private var look = 0
    private var counted = Counters(date: .distantPast)

    public init() {}

    public func counters() -> Counters {
        look += 1
        date += step
        counted.date = date
        counted.allTicks += 1000
        counted.busyTicks += UInt64(load(look) * 1000)
        var traffic = counted.traffic["en0"] ?? .init(received: 0, sent: 0)
        traffic.received += UInt64(load(look + 7) * 5_200_000)
        traffic.sent += UInt64(load(look + 19) * 640_000)
        counted.traffic["en0"] = traffic
        counted.read += UInt64(load(look + 3) * 41_000_000)
        counted.written += UInt64(load(look + 29) * 9_000_000)
        return counted
    }

    public func graphics() -> Double? { load(look + 13) * 0.55 }

    public func memory() -> Vitals.Memory {
        let gigabyte: Int64 = 1_073_741_824
        let apps = Int64((9.4 + 1.8 * sin(Double(look) / 22)) * Double(gigabyte))
        return .init(total: 24 * gigabyte, apps: apps, wired: 3 * gigabyte, compressed: 4 * gigabyte, swap: 2 * gigabyte, pressure: pressure)
    }

    public private(set) var temperatureReadings = 0

    public func readTemperature(_ answer: @escaping (Double?) -> Void) {
        temperatureReadings += 1
        answer(54)
    }
}
