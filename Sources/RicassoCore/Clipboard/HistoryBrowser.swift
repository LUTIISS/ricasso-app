import Foundation
import Observation

/// The state of the history window: what is typed, what is found, what is selected, and what every key does.
@Observable
public final class HistoryBrowser {
    public enum Key: Equatable, Sendable {
        case up, down, first, last
        case enter, plainEnter
        /// Command and a digit from 1 to 9.
        case digit(Int)
        case remove, pin, nextKind, previousKind, escape
    }

    public enum Action: Equatable {
        case paste(Clip, plain: Bool)
        case close
    }

    public var query = "" {
        didSet { if query != oldValue { selectedID = nil } }
    }
    public private(set) var kind: Clip.Kind?
    /// Grows with every opening. The window lives on while it is hidden, so this is how its view learns to start over.
    public private(set) var openings = 0
    private var selectedID: Clip.ID?

    @ObservationIgnored private let history: ClipHistory

    public init(history: ClipHistory) {
        self.history = history
    }

    public var results: [Clip] { history.search(query, kind: kind) }

    /// The first result until another one is chosen, so that Enter always has something to do.
    public func selected(in results: [Clip]) -> Clip? {
        results.first { $0.id == selectedID } ?? results.first
    }

    /// Every opening starts from the same place: hands remember it.
    public func open() {
        reset()
        openings += 1
    }

    private func reset() {
        query = ""
        kind = nil
        selectedID = nil
    }

    public func select(_ id: Clip.ID) {
        selectedID = id
    }

    public func show(_ newKind: Clip.Kind?) {
        kind = newKind
        selectedID = nil
    }

    // MARK: Keys

    /// `nil` when the key only changed something inside the window.
    public func handle(_ key: Key) -> Action? {
        let results = results
        let current = selected(in: results)
        switch key {
        case .up: move(-1, in: results, from: current)
        case .down: move(1, in: results, from: current)
        case .first: selectedID = results.first?.id
        case .last: selectedID = results.last?.id
        case .enter: return current.map { .paste($0, plain: false) }
        case .plainEnter: return current.map { .paste($0, plain: true) }
        case .digit(let digit): return results.indices.contains(digit - 1) ? .paste(results[digit - 1], plain: false) : nil
        case .remove: remove(current, in: results)
        case .pin: pin(current)
        case .nextKind: step(1)
        case .previousKind: step(-1)
        case .escape:
            // The first Escape clears the search, the second one closes the window.
            if query.isEmpty, kind == nil { return .close }
            reset()
        }
        return nil
    }

    private func move(_ distance: Int, in results: [Clip], from current: Clip?) {
        guard let index = results.firstIndex(where: { $0.id == current?.id }) else { return }
        let next = min(max(index + distance, 0), results.count - 1)
        selectedID = results[next].id
    }

    private func remove(_ clip: Clip?, in results: [Clip]) {
        guard let clip, let index = results.firstIndex(where: { $0.id == clip.id }) else { return }
        // The neighbour takes the place, so several clips can be removed one after another.
        let neighbour = results.indices.contains(index + 1) ? results[index + 1] : index > 0 ? results[index - 1] : nil
        history.remove(clip.id)
        selectedID = neighbour?.id
    }

    private func pin(_ clip: Clip?) {
        guard let clip else { return }
        history.togglePin(clip.id)
        // Pinning moves the clip in the list, and the selection moves along.
        selectedID = clip.id
    }

    private func step(_ distance: Int) {
        let all: [Clip.Kind?] = [nil] + Clip.Kind.filters
        let index = all.firstIndex(of: kind) ?? 0
        show(all[(index + distance + all.count) % all.count])
    }
}
