import Foundation
import Observation

/// Where new versions come from, and what happens to them on the disk.
public protocol UpdateSystem: AnyObject {
    var current: Version { get }
    /// The app lies where it cannot be replaced: in another account's hands, on a disk image, or it is a build of our own.
    var canReplaceItself: Bool { get }
    /// Fetched earlier and still waiting. Never older than the app itself.
    var waiting: Version? { get }
    func newest() async throws -> Version
    /// Brings a version here and looks at it closely. When it returns, the version is `waiting`. A `Refusal` is final.
    func fetch(_ version: Version) async throws
    /// Puts the waiting version in the place of the app. It is opened as soon as the app has quit.
    func install() throws
}

/// The version is out, but it is not for this Mac, or it is not ours. Fetching it again would change nothing.
public nonisolated protocol Refusal: Error {}

/// Keeps the app up to date: looks once a day, fetches quietly, and asks before it restarts.
///
/// A restart gives back everything the app holds: a muted microphone is live again, a silenced app is heard, a Mac with its lid
/// closed falls asleep. For none of that a second is short enough, so nothing is installed meanwhile. What has been fetched is
/// put in place at the next start, before anything is held at all.
@Observable
public final class Updates {
    public enum State: Equatable {
        /// Nothing to tell.
        case quiet
        case looking
        case fetching(Version)
        case ready(Version)
        /// There is a new version, but the app cannot put it in its own place.
        case byHand(Version)
        case failed(String)
    }

    /// What a restart would take away right now.
    public enum Hold: Equatable, Sendable {
        case sleep, microphone, sound, files
    }

    public private(set) var state = State.quiet
    public private(set) var lastLook: Date? {
        didSet { save(lastLook) }
    }
    /// The question on the panel was put off. The version is installed at the next start all the same.
    public private(set) var isPutOff = false
    public var isOn: Bool {
        didSet { if isOn, !oldValue { lookIfDue() } }
    }

    public var current: Version { system.current }
    public var canReplaceItself: Bool { system.canReplaceItself }

    @ObservationIgnored private let system: any UpdateSystem
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let save: (Date?) -> Void
    @ObservationIgnored private var lastTry: Date?
    @ObservationIgnored private var refused: (version: Version, reason: String)?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored public var hold: () -> Hold? = { nil }
    /// The new version is in place: quit, and it opens.
    @ObservationIgnored public var onInstalled: () -> Void = {}

    static let interval: TimeInterval = 86_400
    /// Without a network there is no answer. Asked again a little later, not at every opportunity.
    static let retry: TimeInterval = 3600

    public init(system: any UpdateSystem, isOn: Bool = true, lastLook: Date? = nil, now: @escaping () -> Date = { .now }, save: @escaping (Date?) -> Void = { _ in }) {
        self.system = system
        self.isOn = isOn
        self.lastLook = lastLook
        self.now = now
        self.save = save
        if let waiting = system.waiting { state = .ready(waiting) }
    }

    /// The question on the panel, asked only when the answer can be followed at once. Whoever has switched the updates off
    /// finds the answer in the settings, where they have asked.
    public var question: Version? {
        guard case .ready(let version) = state, isOn, !isPutOff, hold() == nil else { return nil }
        return version
    }

    /// Called often: at the start, after waking up, when the panel opens. Looks once a day.
    public func lookIfDue() {
        guard isOn, system.canReplaceItself else { return }
        // A clock that was set back must not stop this for years.
        func isOld(_ date: Date?, _ age: TimeInterval) -> Bool { date.map { abs(now().timeIntervalSince($0)) >= age } ?? true }
        guard isOld(lastLook, Self.interval), isOld(lastTry, Self.retry) else { return }
        look(byHand: false)
    }

    /// Pressed in the settings: then the answer is told, whatever it is.
    public func look() { look(byHand: true) }

    private func look(byHand: Bool) {
        guard work == nil else { return }
        lastTry = now()
        let before = state
        if byHand { state = .looking }
        work = Task { [weak self] in
            await self?.find(byHand: byHand, before: before)
            self?.work = nil
        }
    }

    private func find(byHand: Bool, before: State) async {
        do {
            state = try await bring(try await system.newest(), byHand: byHand)
            lastLook = now()
        } catch {
            // No connection, most of the time. Nobody has asked, so nobody is told, and what was ready before still is.
            state = byHand ? .failed(error.localizedDescription) : before
        }
    }

    private func bring(_ newest: Version, byHand: Bool) async throws -> State {
        guard newest > system.current else { return .quiet }
        guard system.canReplaceItself else { return .byHand(newest) }
        guard newest != system.waiting else { return .ready(newest) }
        if let refused, refused.version == newest, !byHand { return .failed(refused.reason) }
        state = .fetching(newest)
        do { try await system.fetch(newest) } catch let refusal as any Refusal {
            refused = (newest, refusal.localizedDescription)
            return .failed(refusal.localizedDescription)
        }
        isPutOff = false
        return .ready(newest)
    }

    public func putOff() { isPutOff = true }

    public func install() {
        guard case .ready = state, hold() == nil else { return }
        do {
            try system.install()
            onInstalled()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// For the tests: until the look that is under way has ended.
    public func settled() async {
        while let work { await work.value }
    }
}
