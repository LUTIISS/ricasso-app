import Foundation

/// Notices that macOS has frozen an app, and says so once. A frozen window looks like a hung one, and the usual cure for
/// that, Force Quit, throws the unsaved work away.
public final class FreezeWatch {
    private let warmUp: WarmUp
    private let now: () -> Date
    private let tell: ([AppReference]) -> Void
    private var known: Set<AppReference>
    private var lastLook: Date

    /// Going through all processes is not free, so it is done often only while memory is short: that is when apps freeze.
    static func pause(at pressure: Vitals.Pressure) -> TimeInterval { pressure == .normal ? 60 : 10 }

    public init(warmUp: WarmUp, now: @escaping () -> Date = { .now }, tell: @escaping ([AppReference]) -> Void) {
        self.warmUp = warmUp
        self.now = now
        self.tell = tell
        // What was frozen before the start is on the key already.
        known = Set(warmUp.frozen)
        lastLook = now()
    }

    /// Called with every look at the memory.
    public func memoryIs(_ pressure: Vitals.Pressure) {
        guard now().timeIntervalSince(lastLook) >= Self.pause(at: pressure) else { return }
        lastLook = now()
        warmUp.refresh()
        let frozen = Set(warmUp.frozen)
        let news = frozen.subtracting(known)
        // An app that has gone on and froze again is news once more.
        known = frozen
        if !news.isEmpty { tell(news.sorted { $0.name < $1.name }) }
    }
}
