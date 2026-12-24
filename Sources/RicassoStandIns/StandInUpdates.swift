import Foundation
import RicassoCore

/// GitHub and the folder of the app, made up.
public final class StandInUpdates: UpdateSystem {
    public var current: Version
    public var canReplaceItself = true
    public var waiting: Version?
    /// What GitHub answers. Without it there is no network.
    public var out: Version?
    public var fetchError: (any Error)?
    public var installError: (any Error)?
    public private(set) var questions = 0
    public private(set) var fetched: [Version] = []
    public private(set) var installed: [Version] = []

    public init(current: String = "0.3.0", out: String? = nil, waiting: String? = nil) {
        self.current = Version(current)!
        self.out = out.flatMap(Version.init)
        self.waiting = waiting.flatMap(Version.init)
    }

    public func newest() async throws -> Version {
        questions += 1
        guard let out else { throw StandInError(L("GitHub не ответил.", "GitHub did not answer.")) }
        return out
    }

    public func fetch(_ version: Version) async throws {
        fetched.append(version)
        if let fetchError { throw fetchError }
        waiting = version
    }

    public func install() throws {
        if let installError { throw installError }
        if let waiting { installed.append(waiting) }
    }
}
