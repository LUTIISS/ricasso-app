import Foundation
import Observation

/// Wakes up apps that are frozen.
///
/// A frozen app is not hung: it was stopped, by macOS when memory ran out or by hand, and waits to be told to go on.
/// Force Quit would throw its unsaved work away, waking it up keeps everything.
@Observable
public final class WarmUp {
    /// By name. One stopped helper is enough: the window is dead then, whatever the app itself does.
    public private(set) var frozen: [AppReference] = []
    /// What the last press did. Shown for a moment instead of the state.
    public private(set) var outcome: String?

    @ObservationIgnored private let find: () -> [AppReference]
    @ObservationIgnored private let send: ([AppReference]) -> Void
    @ObservationIgnored private var waking: Task<Void, Never>?

    public init(find: @escaping () -> [AppReference] = { [] }, wake: @escaping ([AppReference]) -> Void = { _ in }) {
        self.find = find
        send = wake
        refresh()
    }

    public func refresh() {
        let found = find().sorted { $0.name.lowercased() < $1.name.lowercased() }
        if found != frozen { frozen = found }
    }

    public func wakeUp(_ app: AppReference) { wake([app]) }

    /// Everybody who is frozen. The others are left alone: some of their helpers sleep because macOS wants them to.
    public func wakeAll() {
        refresh()
        if frozen.isEmpty { outcome = L("никто не замёрз", "nobody is frozen") } else { wake(frozen) }
    }

    /// Says what came of it, not what was tried.
    private func wake(_ sleepers: [AppReference]) {
        waking?.cancel()
        send(sleepers)
        waking = Task { [weak self] in
            for _ in 0..<10 {
                guard let self, !Task.isCancelled else { return }
                refresh()
                if !frozen.contains(where: sleepers.contains) { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard let self, !Task.isCancelled else { return }
            let left = frozen.filter(sleepers.contains)
            outcome = if let stuck = left.first {
                left.count == 1 ? L("\(stuck.name) не просыпается", "\(stuck.name) won't wake") : L("не просыпаются \(left.count)", "\(left.count) won't wake")
            } else {
                sleepers.count == 1 ? L("разбудил \(sleepers[0].name)", "woke \(sleepers[0].name)") : L("разбудил \(plural(sleepers.count, "программу", "программы", "программ"))", "woke \(counted(sleepers.count, "app", "apps"))")
            }
        }
    }

    /// Until it is known what came of the last press.
    public func settled() async { await waking?.value }

    public func forgetOutcome() { outcome = nil }

    public var words: String {
        if let outcome { return outcome }
        return switch frozen.count {
        case 0: L("все живы", "all awake")
        case 1: L("замёрз \(frozen[0].name)", "\(frozen[0].name) is frozen")
        default: L("замёрзли \(frozen.count)", "\(frozen.count) are frozen")
        }
    }
}
