import Foundation
import Observation

/// What the removal of apps needs from macOS.
public protocol ProgramsSystem: AnyObject {
    /// `false` while macOS hides the folders of other apps: their sizes are unknown, and it asks about every one of them.
    var seesEverything: Bool { get }
    func installedApps() async -> [InstalledApp]
    /// Everything the app has left, the app itself first.
    func traces(of app: InstalledApp, among installed: [InstalledApp]) async -> [Trace]
    /// Files of apps that are not there any more, by the identifier of the app.
    func leftovers(among installed: [InstalledApp]) async -> [String: [Trace]]
    /// What can be thrown away because it is made again.
    func caches() async -> [CacheSpot]
    /// Takes its time: every file has to be looked at. `nil` when macOS does not let us in.
    func size(of path: String) async -> Int64?
    /// The app itself, its helpers wherever they live, and anything else that runs from one of the paths.
    func isOpen(_ app: InstalledApp, taking paths: [String]) -> Bool
    /// Why the app is still open, or `nil` when it has closed.
    func close(_ app: InstalledApp, taking paths: [String]) async -> String?
    func moveToTrash(_ paths: [String]) async -> TrashResult
    /// Returns what could not be put back, and why.
    func putBack(_ moves: [TrashResult.Move], asAdministrator: Bool) async -> [TrashResult.Failure]
}

public nonisolated struct TrashResult: Equatable, Sendable {
    public struct Move: Equatable, Sendable {
        public var from: String
        public var to: String

        public init(from: String, to: String) { (self.from, self.to) = (from, to) }
    }

    public struct Failure: Equatable, Sendable {
        public enum Reason: Sendable {
            /// Belongs to the administrator or to somebody else.
            case denied
            /// Not in the Trash any more.
            case gone
            /// Something new is in the old place, and it is not to be overwritten.
            case occupied
        }

        public var move: Move
        public var reason: Reason

        public init(move: Move, reason: Reason) { (self.move, self.reason) = (move, reason) }
    }

    public var moves: [Move]
    /// Why something has stayed, in plain words.
    public var problem: String?

    public init(moves: [Move] = [], problem: String? = nil) { (self.moves, self.problem) = (moves, problem) }
}

/// A folder whose contents come back by themselves.
public nonisolated struct CacheSpot: Identifiable, Equatable, Sendable {
    public var path: String
    public var title: String
    /// What it costs to lose it.
    public var note: String

    public init(path: String, title: String, note: String) { (self.path, self.title, self.note) = (path, title, note) }

    public var id: String { path }
}

/// Removing apps together with everything they have left. Only ever into the Trash, and always with a way back.
@Observable
public final class Programs {
    public nonisolated enum Section: String, CaseIterable, Sendable {
        case apps, leftovers, caches
    }

    public nonisolated enum Order: String, CaseIterable, Sendable {
        case size, lastUsed, name
    }

    /// The result of the last removal, with everything needed to undo it.
    public nonisolated struct Removal: Equatable, Sendable {
        public var moves: [TrashResult.Move]
        public var freed: Int64
        /// Paths that are still where they were.
        public var stayed: [String]
        public var problem: String?
        /// A part of it came back, the rest comes only with the password of the administrator.
        public var needsPassword = false
    }

    public private(set) var apps: [InstalledApp] = []
    public private(set) var isLoading = false
    public private(set) var hasLoaded = false
    public private(set) var sizes: [String: Int64] = [:]
    public private(set) var section = Section.apps
    public var query = ""
    public var order = Order.size

    public private(set) var selected: InstalledApp?
    public private(set) var traces: [Trace] = []
    public private(set) var isSearching = false
    /// The selected app was open when it was last looked at.
    public private(set) var isSelectedOpen = false

    public private(set) var leftovers: [(id: String, traces: [Trace])] = []
    public private(set) var caches: [CacheSpot] = []

    /// Somebody can see the sizes. Finding them means reading every folder of every app, and nobody should pay for that with the
    /// window closed. What is left over goes on when it opens again.
    @ObservationIgnored public var isWatched = true {
        didSet {
            guard isWatched != oldValue else { return }
            if isWatched { measure([]) } else { measuring?.cancel() }
        }
    }

    /// Every section has check marks of its own: they are still there after a visit to another one.
    private var choices: [Section: Set<String>] = [:]
    public private(set) var isWorking = false
    public private(set) var lastRemoval: Removal?
    /// Why nothing happened, or not everything.
    public private(set) var refusal: String?

    @ObservationIgnored private let system: any ProgramsSystem
    /// Results of an older search must not land in a newer one.
    @ObservationIgnored private var search = 0
    @ObservationIgnored private var measuring: Task<Void, Never>?
    /// Paths whose size is still to be found, the most interesting ones first.
    @ObservationIgnored private var unmeasured: [String] = []
    @ObservationIgnored private var measuredAt: [String: Date] = [:]
    @ObservationIgnored private let now: () -> Date

    /// A size is good for this long. Afterwards it is shown and found anew.
    static let freshness: TimeInterval = 300

    public init(system: any ProgramsSystem, now: @escaping () -> Date = { .now }) {
        self.system = system
        self.now = now
    }

    public var seesEverything: Bool { system.seesEverything }

    // MARK: Looking around

    /// Every time the page opens: apps come and go while Ricasso runs.
    public func load() async {
        guard !isLoading, !isWorking else { return }
        isLoading = true
        apps = await system.installedApps()
        isLoading = false
        hasLoaded = true
        if let selected, !apps.contains(where: { $0.path == selected.path }), !isWorking { deselect() }
        measure(apps.map(\.path))
    }

    public var visibleApps: [InstalledApp] {
        let found = query.isEmpty ? apps : apps.filter { app in
            app.name.localizedStandardContains(query) || app.bundleID.localizedStandardContains(query)
        }
        return found.sorted { first, second in
            switch order {
            case .size: (sizes[first.path] ?? -1, second.name) > (sizes[second.path] ?? -1, first.name)
            // The ones nobody has opened for the longest time first: they are the ones to go. Those nobody knows about last.
            case .lastUsed: (first.lastUsed ?? .distantFuture, first.name) < (second.lastUsed ?? .distantFuture, second.name)
            case .name: first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
        }
    }

    public func open(_ section: Section) async {
        guard self.section != section, !isWorking else { return }
        self.section = section
        refusal = nil
        switch section {
        case .apps: break
        case .leftovers: await findLeftovers()
        case .caches: await findCaches()
        }
    }

    public func select(_ app: InstalledApp) async {
        guard !isWorking else { return }
        await search(for: app)
    }

    private func search(for app: InstalledApp) async {
        search += 1
        let own = search
        selected = app
        traces = []
        choices[.apps] = []
        refusal = nil
        isSearching = true
        isSelectedOpen = false
        // Whose a file is depends on all the others, and one may have been installed a minute ago.
        let installed = await system.installedApps()
        let found = await system.traces(of: installed.first { $0.path == app.path } ?? app, among: installed)
        guard own == search else { return }
        isSearching = false
        traces = found
        choices[.apps] = app.refusal == nil ? Set(found.filter { $0.doubt == nil }.map(\.path)) : []
        lookWhetherOpen()
        measure(found.map(\.path))
    }

    private func deselect() {
        search += 1
        selected = nil
        traces = []
        isSearching = false
        choices[.apps] = []
    }

    /// An app may be opened or closed while its files are on the screen.
    public func lookWhetherOpen() {
        guard let selected, !isWorking else { return }
        let isOpen = system.isOpen(selected, taking: traces.map(\.path))
        if isOpen != isSelectedOpen { isSelectedOpen = isOpen }
    }

    private func findLeftovers() async {
        isSearching = true
        let found = await system.leftovers(among: await system.installedApps())
        isSearching = false
        leftovers = found.map { (id: $0.key, traces: $0.value) }.sorted { $0.id.lowercased() < $1.id.lowercased() }
        measure(leftovers.flatMap(\.traces).map(\.path))
    }

    private func findCaches() async {
        isSearching = true
        caches = await system.caches()
        isSearching = false
        measure(caches.map(\.path))
    }

    /// One after another: the disk is one, and somebody works on this Mac. What was asked for last goes first, because
    /// that is what the person is looking at.
    private func measure(_ paths: [String]) {
        let wanted = paths.filter { path in measuredAt[path].map { now().timeIntervalSince($0) >= Self.freshness } ?? true }
        unmeasured = wanted + unmeasured.filter { !wanted.contains($0) }
        guard isWatched, measuring == nil, !unmeasured.isEmpty else { return }
        measuring = Task { [weak self, system] in
            while !Task.isCancelled, let path = self?.nextToMeasure() {
                let size = await system.size(of: path)
                if Task.isCancelled { self?.unmeasured.insert(path, at: 0) } else { self?.note(size, of: path) }
            }
            self?.measuring = nil
            // Opened again before the last folder was let go.
            self?.measure([])
        }
    }

    private func nextToMeasure() -> String? { unmeasured.isEmpty ? nil : unmeasured.removeFirst() }

    private func note(_ size: Int64?, of path: String) {
        measuredAt[path] = now()
        guard let size else { return }
        sizes[path] = size
        // Many gigabytes are seldom settings: more likely it is something a person has made.
        guard size >= Precious.size, let index = traces.firstIndex(where: { $0.path == path && $0.doubt == nil && ($0.kind == .data || $0.kind == .container) }) else { return }
        traces[index].doubt = .precious
        choices[.apps]?.remove(path)
    }

    /// For the tests: the sizes are there.
    public func measured() async { await measuring?.value }

    // MARK: Choosing

    /// Paths with a check mark, in the section that is open.
    public var chosen: Set<String> { choices[section] ?? [] }
    public func isChosen(_ path: String) -> Bool { chosen.contains(path) }

    public func toggle(_ paths: [String]) {
        guard !isWorking else { return }
        if paths.allSatisfy(chosen.contains) { choices[section, default: []].subtract(paths) } else { choices[section, default: []].formUnion(paths) }
    }

    public func size(of paths: some Sequence<String>) -> Int64 { paths.reduce(0) { $0 + (sizes[$1] ?? 0) } }
    public var chosenSize: Int64 { size(of: chosen) }
    /// Without full access to the disk macOS does not tell the size of everything.
    public var isChosenSizeWhole: Bool { chosen.allSatisfy { sizes[$0] != nil } }

    public var hasToClose: Bool { isSelectedOpen && section == .apps && !chosen.isEmpty }

    // MARK: Removing

    /// What goes is decided at the moment of the press. Whatever is clicked while the app closes does not count.
    public func removeChosen() async {
        guard !isWorking, !chosen.isEmpty else { return }
        let paths = Self.withoutNested(chosen)
        let app = section == .apps ? selected : nil
        refusal = nil
        if let reason = app?.refusal {
            refusal = reason
            return
        }
        isWorking = true
        defer { isWorking = false }
        // A running app writes its files anew the moment they are gone.
        if let app, system.isOpen(app, taking: paths), let reason = await system.close(app, taking: paths) {
            refusal = reason
            return
        }
        let result = await system.moveToTrash(paths)
        guard !result.moves.isEmpty else {
            // The way back from the removal before this one stays open.
            refusal = result.problem ?? L("Ничего не убрано.", "Nothing was removed.")
            return
        }
        let gone = Set(result.moves.map(\.from))
        lastRemoval = Removal(moves: result.moves, freed: size(of: gone), stayed: paths.filter { !gone.contains($0) }, problem: result.problem)
        forget(gone)
    }

    /// A folder takes along what is inside of it.
    static func withoutNested(_ paths: Set<String>) -> [String] {
        paths.filter { path in !paths.contains { $0 != path && path.hasPrefix($0 + "/") } }.sorted()
    }

    private func forget(_ gone: Set<String>) {
        func isGone(_ path: String) -> Bool { gone.contains(path) || gone.contains { path.hasPrefix($0 + "/") } }
        for section in Section.allCases { choices[section] = choices[section]?.filter { !isGone($0) } }
        for path in sizes.keys where isGone(path) { sizes[path] = nil }
        for path in measuredAt.keys where isGone(path) { measuredAt[path] = nil }
        traces.removeAll { isGone($0.path) }
        leftovers = leftovers.compactMap { group in
            let rest = group.traces.filter { !isGone($0.path) }
            return rest.isEmpty ? nil : (group.id, rest)
        }
        caches.removeAll { isGone($0.path) }
        apps.removeAll { isGone($0.path) }
        if let selected, isGone(selected.path) {
            isSelectedOpen = false
            if traces.isEmpty { deselect() }
        }
    }

    /// Puts everything back where it was. What belongs to the administrator stays for a second press, with the password.
    public func undo() async {
        guard var removal = lastRemoval, !removal.moves.isEmpty, !isWorking else { return }
        isWorking = true
        let failures = await system.putBack(removal.moves, asAdministrator: removal.needsPassword)
        isWorking = false
        let moves = removal.moves
        removal.moves = failures.filter { $0.reason == .denied }.map(\.move)
        removal.needsPassword = true
        lastRemoval = removal.moves.isEmpty ? nil : removal

        await load()
        switch section {
        case .apps: if let app = apps.first(where: { app in moves.contains { $0.from == app.path } }) ?? selected { await search(for: app) }
        case .leftovers: await findLeftovers()
        case .caches: await findCaches()
        }
        refusal = Self.words(for: failures)
    }

    private static func words(for failures: [TrashResult.Failure]) -> String? {
        func names(_ reason: TrashResult.Failure.Reason) -> String? {
            let names = failures.filter { $0.reason == reason }.map { name(of: $0.move.from) }
            return names.isEmpty ? nil : names.joined(separator: ", ")
        }
        let words = [names(.gone).map { L("В Корзине уже нет: \($0).", "No longer in the Trash: \($0).") }, names(.occupied).map { L("На старом месте уже новое: \($0). Прежнее осталось в Корзине.", "There is something new in the old place: \($0). The former one stays in the Trash.") }].compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    public func dismissResult() {
        lastRemoval = nil
        refusal = nil
    }

    public nonisolated static func name(of path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }
}
