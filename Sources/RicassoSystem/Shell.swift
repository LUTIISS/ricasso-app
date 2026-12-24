import Foundation
import RicassoCore

/// Runs a command and waits for it without holding up the interface.
nonisolated enum Shell {
    struct Result: Sendable, Equatable {
        var status: Int32
        var output = ""
        var errors = ""

        static let noAnswer: Int32 = -2
    }

    /// `limit: nil` waits as long as it takes, for example for a person to type a password.
    static func run(_ path: String, _ arguments: [String], limit: TimeInterval? = 10) async -> Result {
        await withCheckedContinuation { continuation in
            let answer = Once { continuation.resume(returning: $0) }
            let process = Process()
            process.executableURL = URL(filePath: path)
            process.arguments = arguments
            let output = Words()
            let errors = Words()
            process.standardOutput = output.pipe
            process.standardError = errors.pipe
            process.standardInput = FileHandle.nullDevice

            // It is over when macOS says so and nothing more can come. `waitUntilExit` only looks for the end every 65 milliseconds.
            // It is also the best guess why a command that takes ten was once waited for in vain, for a minute (macOS 27.0.1).
            let parts = DispatchGroup()
            parts.enter()
            process.terminationHandler = { _ in parts.leave() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                parts.leave()
                answer.give(Result(status: -1, errors: error.localizedDescription))
                return
            }
            // Both at once: a command with a lot to say on one side stands still until somebody listens there.
            output.listen(in: parts)
            errors.listen(in: parts)
            parts.notify(queue: .global(qos: .userInitiated)) {
                answer.give(Result(status: process.terminationStatus, output: output.text, errors: errors.text))
            }
            if let limit {
                // `sudo` runs as root and cannot be stopped from here, so the waiting ends, whatever the command does.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + limit) { [weak process] in
                    guard answer.give(Result(status: Result.noAnswer, errors: L("нет ответа за \(Int(limit)) с", "no answer in \(Int(limit)) s"))) else { return }
                    let isAtWork = process?.isRunning == true
                    Journal.trouble("no answer from \(URL(filePath: path).lastPathComponent) in \(limit) s, \(isAtWork ? "it is still at work" : "although it has ended")")
                    if isAtWork { process?.terminate() }
                }
            }
        }
    }

    /// Everything a command says on one side.
    private final class Words: @unchecked Sendable {
        let pipe = Pipe()
        /// Complete as soon as the group is.
        private(set) var text = ""

        func listen(in group: DispatchGroup) {
            DispatchQueue.global(qos: .userInitiated).async(group: group) { [self] in
                text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    /// Two may answer, the first one counts.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var action: ((Result) -> Void)?

        init(_ action: @escaping (Result) -> Void) { self.action = action }

        /// `false` when somebody else was quicker.
        @discardableResult
        func give(_ result: Result) -> Bool {
            lock.lock()
            let action = action
            self.action = nil
            lock.unlock()
            action?(result)
            return action != nil
        }
    }
}
