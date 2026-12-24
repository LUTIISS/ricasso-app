import Darwin
import Foundation
import RicassoCore
@testable import RicassoSystem
import Testing

@Suite struct ProcessListTests {
    @Test func `the table of ps is read line by line, spaces in the path included`() {
        let table = """
            1     0     0 Ss   ??       85:57.50  15408 /sbin/launchd
          412     1   501 T    ??        0:02.35   1024 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
          500   412   502 S+   ttys003 147:55.05 204800 /bin/zsh
        broken line
        """
        #expect(ProcessList.rows(parsing: table) == [
            ProcessRow(pid: 1, parent: 0, owner: 0, path: "/sbin/launchd", processorTime: 85 * 60 + 57.5, memory: 15408 * 1024),
            ProcessRow(pid: 412, parent: 1, owner: 501, path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", isFrozen: true, processorTime: 2.35, memory: 1_048_576),
            ProcessRow(pid: 500, parent: 412, owner: 502, path: "/bin/zsh", hasTerminal: true, processorTime: 147 * 60 + 55.05, memory: 209_715_200),
        ])
    }

    @Test func `the kernel knows this process, its parent and its owner`() throws {
        let own = try #require(ProcessList.rows().first { $0.pid == getpid() })
        #expect(own.parent == getppid())
        #expect(own.owner == getuid())
        #expect(!own.isFrozen)
        #expect(!ProcessList.rows(of: getuid()).contains { $0.owner != getuid() })
    }

    @Test func `the loaded table comes with memory and time for everybody`() async throws {
        let rows = await ProcessList.loadedRows()
        #expect(rows.count > 50)
        #expect(try #require(rows.first { $0.pid == getpid() }).memory > 1_000_000)
        #expect(try #require(rows.first { $0.pid == 1 }).processorTime > 0)
    }

    /// What macOS does when the swap is full cannot be staged here, so the rule is tested on its own.
    @Test func `an app paused by macOS is frozen until it goes on, although its mark stays`() {
        let (running, paused) = (UInt32(SRUN), UInt32(PROC_FLAG_PA_SUSP | PROC_FLAG_LP64))
        #expect(ProcessList.isFrozen(status: running, flags: paused, suspendCount: 1))
        #expect(!ProcessList.isFrozen(status: running, flags: paused, suspendCount: 0))
        // A page of the browser in the background.
        #expect(!ProcessList.isFrozen(status: running, flags: UInt32(PROC_FLAG_LP64), suspendCount: 2))
        #expect(ProcessList.isFrozen(status: UInt32(SSTOP), flags: 0, suspendCount: 1))
        // Standing at a breakpoint in Xcode.
        #expect(!ProcessList.isFrozen(status: UInt32(SSTOP), flags: UInt32(PROC_FLAG_TRACED), suspendCount: 1))
        // When the kernel does not answer the second question, the mark has to do.
        #expect(ProcessList.isFrozen(status: running, flags: paused, suspendCount: nil))
    }

    @Test func `a stopped process is seen as frozen, and wakes up`() async throws {
        let sleeper = Process()
        sleeper.executableURL = URL(filePath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate() }
        let pid = sleeper.processIdentifier
        func isFrozen() -> Bool? { ProcessList.rows(of: getuid()).first { $0.pid == pid }?.isFrozen }
        // Somebody else on this Mac may be frozen too, so only one direction can be checked.
        defer { #expect(sleeper.isRunning) }
        func becomes(_ wanted: Bool) async throws -> Bool {
            for _ in 0..<50 {
                if isFrozen() == wanted { return true }
                try await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        #expect(try await becomes(false))
        #expect(ProcessList.suspendCount(of: pid) == 0)
        kill(pid, SIGSTOP)
        #expect(try await becomes(true))
        #expect(ProcessList.suspendCount(of: pid) == 1)
        #expect(ProcessList.isAnyoneFrozen(of: getuid()))
        #expect(ProcessList.wake(pid))
        #expect(try await becomes(false))
    }
}
