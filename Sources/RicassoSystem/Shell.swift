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
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                answer.give(Result(status: -1, errors: error.localizedDescription))
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let outputText = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let errorText = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                answer.give(Result(
                    status: process.terminationStatus,
                    output: outputText.trimmingCharacters(in: .whitespacesAndNewlines),
                    errors: errorText.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }
            if let limit {
                // `sudo` runs as root and cannot be stopped from here, so the waiting ends, whatever the command does.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + limit) {
                    answer.give(Result(status: Result.noAnswer, errors: L("нет ответа за \(Int(limit)) с", "no answer in \(Int(limit)) s")))
                    if process.isRunning { process.terminate() }
                }
            }
        }
    }

    /// Two may answer, the first one counts.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var action: ((Result) -> Void)?

        init(_ action: @escaping (Result) -> Void) { self.action = action }

        func give(_ result: Result) {
            lock.lock()
            let action = action
            self.action = nil
            lock.unlock()
            action?(result)
        }
    }
}
