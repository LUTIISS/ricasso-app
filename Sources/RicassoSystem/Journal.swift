import OSLog

/// Notes for finding out later what went wrong. Never the contents of the clipboard, only facts about the system.
/// To read them: `log show --last 1h --info --predicate 'subsystem == "com.sergeyaik.ricasso"'`.
public nonisolated enum Journal {
    private static let logger = Logger(subsystem: "com.sergeyaik.ricasso", category: "app")

    public static func note(_ text: String) { logger.notice("\(text, privacy: .public)") }
    public static func trouble(_ text: String) { logger.error("\(text, privacy: .public)") }
}
