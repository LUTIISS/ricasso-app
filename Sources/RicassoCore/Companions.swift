import Foundation
import Observation

/// The apps that are open right now, for "until this app is closed".
@Observable
public final class RunningApps {
    public private(set) var list: [AppReference] = []

    @ObservationIgnored private let find: () -> [AppReference]

    public init(find: @escaping () -> [AppReference] = { [] }) {
        self.find = find
        refresh()
    }

    public func refresh() {
        let found = find()
        if found != list { list = found }
    }

    /// The menu can be a moment behind. An app that is already closed will never close again.
    public func isRunning(_ app: AppReference) -> Bool { find().contains { $0.bundleID == app.bundleID } }
}

/// Offers, once, to open Ricasso at login. After a power failure nobody else would give sleep back or hold the microphone.
@Observable
public final class LoginInvitation {
    public private(set) var isOpen: Bool

    @ObservationIgnored private let answer: (Bool) -> Void

    public init(isOpen: Bool = false, answer: @escaping (Bool) -> Void = { _ in }) {
        self.isOpen = isOpen
        self.answer = answer
    }

    public func accept() { reply(true) }
    public func decline() { reply(false) }

    private func reply(_ accepted: Bool) {
        guard isOpen else { return }
        isOpen = false
        answer(accepted)
    }
}
