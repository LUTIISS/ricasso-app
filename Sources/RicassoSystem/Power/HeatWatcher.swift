import Foundation
import RicassoCore

/// How hot the Mac is, as macOS sees it.
@MainActor public final class HeatWatcher {
    private var observer: (any NSObjectProtocol)?

    public init(onChange: @escaping @MainActor (Heat) -> Void) {
        // macOS starts to announce changes only after the state was read once.
        onChange(Self.read())
        observer = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { onChange(Self.read()) }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    public nonisolated static func read() -> Heat {
        switch ProcessInfo.processInfo.thermalState {
        case .critical: .dangerous
        case .serious: .hot
        default: .normal
        }
    }
}
