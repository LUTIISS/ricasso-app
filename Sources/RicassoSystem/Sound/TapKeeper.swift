import Foundation
import RicassoCore

/// A tap at work. Letting go of the object gives the app its own sound back.
protocol AppTapping: AnyObject {
    var gain: Float { get set }
    /// Has a sound of the app come through? Silence is no proof of anything.
    var hasHeard: Bool { get }
    /// The app opened or closed a helper process.
    func follow(_ processes: Set<AudioObject>) throws
    /// Waits for the next sound of the app without running.
    func rest() throws
}

/// Keeps the taps in line with what the apps do: creates, updates and drops them.
///
/// The order matters to the ear. A new tap starts before the old one goes, otherwise the app would be heard at full
/// volume in between. A tap also outlives its reason for a moment: apps stop and start again within a few hundredths
/// of a second, and a fader passes through 100 % while it is being moved.
final class TapKeeper {
    typealias Make = (TapKind, Set<AudioObject>, Float) throws -> any AppTapping

    private struct Entry {
        var taps: [TapKind: any AppTapping] = [:]
        /// When the taps go, if nothing changes until then.
        var expires: Date?
        /// When the taps of a muted app that has gone quiet stop running, and whether they have. They wait for its next sound.
        var rests: Date?
        var isResting = false
        /// When taps that have not delivered a sound yet are made anew, and how often that has been done.
        var doubted: Date?
        var attempts = 0
        /// The default output the taps were made for.
        var output: AudioObject?
        /// What macOS refused last time. Not tried again until something changes, or the attempts would never end.
        var refused: (kinds: Set<TapKind>, processes: Set<AudioObject>, error: any Error)?
    }

    private(set) var gains: [String: Float] = [:]
    private var apps: [String: AppSound] = [:]
    private var defaultOutput: AudioObject?
    private var entries: [String: Entry] = [:]

    /// The tap of this app has delivered nothing and was made anew.
    var onDoubt: (String) -> Void = { _ in }

    private let make: Make
    private let shape: (AudioObject) -> OutputShape
    private let now: () -> Date

    /// After the last sound. A running tap keeps the Mac from falling asleep, so not for long.
    static let quietTime: TimeInterval = 20
    /// After the fader has reached the top.
    static let fullVolumeTime: TimeInterval = 2
    /// How long a tap may deliver nothing while the app plays. The first sound takes a few hundredths of a second, on headphones
    /// that have to wake up a few seconds.
    static let patience: [TimeInterval] = [0.5, 1, 2, 4, 8]

    init(now: @escaping () -> Date = { .now }, shape: @escaping (AudioObject) -> OutputShape, make: @escaping Make) {
        self.now = now
        self.shape = shape
        self.make = make
    }

    /// Output devices with a tap on them: changes of their format matter.
    var outputs: Set<AudioObject> { Set(entries.values.flatMap { $0.taps.keys.map(\.output) }) }
    var tappedApps: Set<String> { Set(entries.filter { !$0.value.taps.isEmpty }.keys) }
    var nextExpiry: Date? { entries.values.flatMap { [$0.expires, $0.rests, $0.doubted] }.compactMap(\.self).min() }

    // MARK: Input

    func update(apps: [String: AppSound], defaultOutput: AudioObject?) {
        self.apps = apps
        self.defaultOutput = defaultOutput
        for id in Set(entries.keys).union(gains.keys) { try? settle(id) }
    }

    func setGain(_ gain: Float, for id: String) throws {
        // The fader sends the same value many times. Only a new one is a reason to try a refused tap again.
        if gains[id] ?? 1 != gain { entries[id]?.refused = nil }
        gains[id] = gain == 1 ? nil : gain
        try settle(id)
    }

    /// The device changed its format: whatever runs on it has to be built anew.
    func rebuild(on output: AudioObject) {
        for id in entries.keys {
            guard let old = entries[id]?.taps.filter({ $0.key.output == output }), !old.isEmpty else { continue }
            old.keys.forEach { entries[id]?.taps[$0] = nil }
            // The old ones hold on until the new ones run.
            withExtendedLifetime(old) { try? settle(id) }
        }
    }

    /// Nothing that ran before is worth keeping. The volumes stay, and the next `update` puts them to work again.
    func forget() {
        entries = [:]
        apps = [:]
    }

    func releaseAll() {
        gains = [:]
        entries = [:]
    }

    /// Called when `nextExpiry` has come.
    func expire() {
        for id in entries.keys { try? settle(id) }
    }

    // MARK: Settling

    private func settle(_ id: String) throws {
        guard let app = apps[id], !app.processes.isEmpty else {
            entries[id] = nil
            return
        }
        let gain = gains[id] ?? 1
        var entry = entries[id] ?? Entry()
        // Between its sounds an app says nothing about where it plays. What holds a muted one then holds on.
        let isWaiting = gain == 0 && !app.isPlaying && !entry.taps.isEmpty && entry.output == defaultOutput
        let kinds = isWaiting ? Set(entry.taps.keys) : Set(try TapPlan.taps(for: app, gain: gain, defaultOutput: defaultOutput, shape: shape))

        if kinds.isEmpty {
            (entry.rests, entry.isResting) = (nil, false)
            (entry.doubted, entry.attempts) = (nil, 0)
            // Nothing is needed any more. Not at once, though.
            let limit = now().addingTimeInterval(gain == 1 ? Self.fullVolumeTime : Self.quietTime)
            let expires = min(entry.expires ?? limit, limit)
            guard !entry.taps.isEmpty, now() < expires else {
                entries[id] = nil
                return
            }
            entry.expires = expires
            entry.taps.values.forEach { $0.gain = gain }
            entries[id] = entry
            return
        }

        entry.expires = nil
        if let refused = entry.refused, refused.kinds == kinds, refused.processes == app.processes {
            entries[id] = entry
            throw refused.error
        }
        entry.refused = nil
        do {
            for kind in kinds {
                if let tap = entry.taps[kind] {
                    tap.gain = gain
                    try tap.follow(app.processes)
                } else {
                    entry.taps[kind] = try make(kind, app.processes, gain)
                    entry.doubted = nil
                }
            }
            for kind in entry.taps.keys where !kinds.contains(kind) { entry.taps[kind] = nil }
            entry.output = defaultOutput
            try settleRest(&entry, isPlaying: app.isPlaying)
            try settleDoubt(&entry, of: id, app, gain)
            entries[id] = entry
        } catch {
            // Loud and honest beats silent: without a working tap the app plays by itself.
            entries[id] = Entry(refused: (kinds, app.processes, error))
            throw error
        }
    }

    /// Now and then Core Audio makes a tap that mutes the app and never delivers a sound: seen on macOS 26, once in a dozen. It
    /// answers like any other, so the only proof is a sound that has come through. Without one the tap is made anew, ever
    /// more slowly and not for good, because the app may really be playing silence.
    private func settleDoubt(_ entry: inout Entry, of id: String, _ app: AppSound, _ gain: Float) throws {
        let deaf = entry.taps.filter { !$0.value.hasHeard }.keys
        // Whoever is muted is not missed.
        guard app.isPlaying, gain > 0, !deaf.isEmpty else {
            (entry.doubted, entry.attempts) = (nil, 0)
            return
        }
        guard entry.attempts < Self.patience.count else { return }
        let doubted = entry.doubted ?? now().addingTimeInterval(Self.patience[entry.attempts])
        entry.doubted = doubted
        guard now() >= doubted else { return }
        for kind in deaf { entry.taps[kind] = try make(kind, app.processes, gain) }
        entry.attempts += 1
        entry.doubted = entry.attempts < Self.patience.count ? now().addingTimeInterval(Self.patience[entry.attempts]) : nil
        onDoubt(id)
    }

    /// A running tap keeps the Mac from falling asleep, and a muted app may stay quiet for hours.
    private func settleRest(_ entry: inout Entry, isPlaying: Bool) throws {
        if isPlaying {
            (entry.rests, entry.isResting) = (nil, false)
        } else if !entry.isResting {
            let rests = entry.rests ?? now().addingTimeInterval(Self.quietTime)
            entry.rests = rests
            guard now() >= rests else { return }
            for tap in entry.taps.values { try tap.rest() }
            (entry.rests, entry.isResting) = (nil, true)
        }
    }
}
