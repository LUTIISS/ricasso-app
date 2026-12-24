import AppKit
import RicassoCore

/// Reads and writes a pasteboard whole, with every type the source app left on it.
///
/// Always on the main thread. NSPasteboard falls apart when it is read from another one, even through an object of its
/// own: a test with four reading threads crashed within seconds.
public enum Pasteboard {
    public static func types(on pasteboard: NSPasteboard) -> [String] {
        (pasteboard.pasteboardItems ?? []).flatMap { $0.types.map(\.rawValue) } + (pasteboard.types ?? []).map(\.rawValue)
    }

    /// `nil` when the pasteboard is empty or holds more than is worth keeping.
    ///
    /// Some apps draw a type only when somebody asks for it, and a big document takes them a while. `patience` is how
    /// long that may hold up the panel and the mute key. The richest types come first, so the rest can be missed.
    public static func read(_ pasteboard: NSPasteboard, limit: Int = ClipRules.byteLimit, patience: TimeInterval = 1) -> ClipContents? {
        let start = Date.now
        var total = 0
        var items: [ClipContents.Item] = []
        for item in pasteboard.pasteboardItems ?? [] {
            let types = item.types.map(\.rawValue)
            // The same picture without compression, often ten times the size.
            let isRedundant = { (type: String) in type == PasteboardType.tiff && (types.contains(PasteboardType.png) || types.contains(PasteboardType.jpeg)) }
            var representations: [ClipContents.Representation] = []
            for type in types where !isRedundant(type) {
                // The text is always worth waiting for: the search lives on it.
                if Date.now.timeIntervalSince(start) > patience, !representations.isEmpty, type != PasteboardType.text { continue }
                guard let data = item.data(forType: .init(type)) else { continue }
                total += data.count
                guard total <= limit else { return nil }
                representations.append(.init(type: type, data: data))
            }
            if !representations.isEmpty { items.append(.init(representations)) }
        }
        return items.isEmpty ? nil : ClipContents(items: items)
    }

    /// `isPassing`: the contents are here for a moment, and every history, the one in macOS too, should look away.
    public static func write(_ contents: ClipContents, to pasteboard: NSPasteboard, isPassing: Bool = false, isSensitive: Bool = false) {
        pasteboard.clearContents()
        // Counts only between clearing and writing.
        if isPassing || isSensitive { markSensitive(pasteboard) }
        let items = contents.items.enumerated().map { index, item in
            let result = NSPasteboardItem()
            for representation in item.representations { result.setData(representation.data, forType: .init(representation.type)) }
            if index == 0 {
                result.setData(Data(), forType: .init(PasteboardType.ownMark))
                if isPassing { result.setData(Data(), forType: .init("org.nspasteboard.TransientType")) }
            }
            return result
        }
        pasteboard.writeObjects(items)
    }

    // MARK: Sensitive copies

    /// Passwords from Safari and the Passwords app carry no special type. macOS keeps a flag of its own for them, which
    /// has no public name. When it disappears one day, the test for it fails before anybody's password is stored.
    public static func isSensitive(_ pasteboard: NSPasteboard) -> Bool {
        guard pasteboard.responds(to: Selector(("_shouldExcludeFromHistory"))) else { return false }
        return pasteboard.value(forKey: "shouldExcludeFromHistory") as? Bool == true
    }

    static var knowsSensitiveCopies: Bool {
        NSPasteboard.instancesRespond(to: Selector(("_shouldExcludeFromHistory"))) && NSPasteboard.instancesRespond(to: Selector(("_setShouldExcludeFromHistory:")))
    }

    static func markSensitive(_ pasteboard: NSPasteboard) {
        let selector = Selector(("_setShouldExcludeFromHistory:"))
        guard let method = class_getInstanceMethod(NSPasteboard.self, selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Setter.self)(pasteboard, selector, true)
    }
}

/// Remembers who was in front a moment ago. A copy is noticed up to half a second after it was made, and by then the user
/// may already be in another app.
@MainActor public final class FrontApps {
    private var current: AppReference?
    private var previous: (app: AppReference, until: Date)?
    private var observer: (any NSObjectProtocol)?
    private let now: () -> Date

    /// Longer than the time between two looks at the pasteboard, together with the second look.
    static let memory: TimeInterval = 0.6

    public init(now: @escaping () -> Date = { .now }) {
        self.now = now
        current = NSWorkspace.shared.frontmostApplication.flatMap(Self.reference)
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.activated(app.flatMap(Self.reference)) }
        }
    }

    isolated deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    private nonisolated static func reference(_ app: NSRunningApplication) -> AppReference? {
        app.bundleIdentifier.map { AppReference(bundleID: $0, name: app.localizedName ?? $0) }
    }

    func activated(_ app: AppReference?) {
        guard app != current else { return }
        if let current { previous = (current, now()) }
        current = app
    }

    /// The likely source of a fresh copy comes first: people copy and then switch, not the other way round.
    public var recent: [AppReference] {
        let before = previous.flatMap { now().timeIntervalSince($0.until) < Self.memory ? $0.app : nil }
        return [before, current].compactMap(\.self)
    }
}

/// Notices copies. macOS sends no notification about them, so the counter of changes is looked at a few times a second.
public final class PasteboardWatcher {
    public enum Access: Sendable {
        case allowed, denied
        /// macOS shows a question every time. A history that asks about every copy is no use to anyone.
        case asks
    }

    public var ignoredApps: Set<String> = []
    public private(set) var isPaused = false
    /// Called when a copy went by unseen, and when copies can be seen again.
    public var onAccess: (Access) -> Void = { _ in }

    private let pasteboard: NSPasteboard
    private let recentApps: @MainActor () -> [AppReference]
    private let onCopy: (ClipContents, AppReference?) -> Void
    private var lastChange: Int
    private var timer: Timer?

    /// A change that has been seen once. It is read when the second look finds it the same.
    private struct Sighting {
        var count: Int
        var types: [String]
        /// Whoever was in front around that moment.
        var suspects: [AppReference]
    }

    private var sighting: Sighting?

    static let interval: TimeInterval = 0.35
    static let secondLook: TimeInterval = 0.06

    public init(
        pasteboard: NSPasteboard = .general,
        recentApps: @escaping @MainActor () -> [AppReference],
        onCopy: @escaping (ClipContents, AppReference?) -> Void
    ) {
        self.pasteboard = pasteboard
        self.recentApps = recentApps
        self.onCopy = onCopy
        lastChange = pasteboard.changeCount
    }

    public var access: Access {
        switch pasteboard.accessBehavior {
        case .alwaysDeny: .denied
        case .ask: .asks
        default: .allowed
        }
    }

    public func start() {
        guard timer == nil else { return }
        // What was copied while nobody was watching was not meant to be remembered.
        lastChange = pasteboard.changeCount
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        // Lets macOS wake up for several timers at once.
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        sighting = nil
    }

    /// While Ricasso copies and pastes on its own, for example to fix the layout. What was copied a moment ago still counts.
    public func pause() {
        guard !isPaused else { return }
        if timer != nil, pasteboard.changeCount != lastChange { remember(sighting ?? sight()) }
        isPaused = true
    }

    /// `seen`: the last change that was our own. Anything after it is a copy like any other.
    public func resume(seen: Int) {
        lastChange = seen
        sighting = nil
        isPaused = false
    }

    public func check() {
        guard !isPaused, pasteboard.changeCount != lastChange else { return }
        // The counter goes up when the old contents are cleared, before the new ones are there, and does not move again.
        // So a change is read only when two looks in a row find the same, and an empty pasteboard is looked at again.
        let now = sight()
        guard let before = sighting, before.count == now.count, before.types == now.types, !now.types.isEmpty else {
            sighting = now
            if !now.types.isEmpty, timer != nil {
                Timer.scheduledTimer(withTimeInterval: Self.secondLook, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            }
            return
        }
        remember(before)
    }

    private func sight() -> Sighting {
        Sighting(count: pasteboard.changeCount, types: Pasteboard.types(on: pasteboard), suspects: recentApps())
    }

    private func remember(_ sighting: Sighting) {
        self.sighting = nil
        lastChange = sighting.count
        let access = access
        onAccess(access)
        guard access == .allowed, !sighting.types.isEmpty, !Pasteboard.isSensitive(pasteboard) else { return }
        guard sighting.suspects.allSatisfy({ !ignoredApps.contains($0.bundleID) }) else { return }
        let source = sighting.suspects.first
        guard ClipRules.mayRemember(types: sighting.types, source: source, ignoredApps: ignoredApps) else { return }
        guard let contents = Pasteboard.read(pasteboard) else { return }
        onCopy(contents, source)
    }
}
