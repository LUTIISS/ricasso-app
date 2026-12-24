import Foundation
import IOKit.pwr_mgt
import RicassoCore
@testable import RicassoSystem
import Synchronization
import Testing

@Suite struct PowerTests {
    /// The power assertions macOS sees from this process.
    func assertions() -> [String] {
        var all: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let all = all?.takeRetainedValue() as? [Int: [[String: Any]]] else { return [] }
        return (all[Int(getpid())] ?? [])
            .filter { ($0[kIOPMAssertionNameKey] as? String)?.hasPrefix("Ricasso keeps") == true }
            .compactMap { $0["AssertionTrueType"] as? String ?? $0[kIOPMAssertionTypeKey] as? String }
            .sorted()
    }

    @Test func `macOS sees that the Mac is kept awake, and sees when it no longer is`() throws {
        let power = SystemPower()
        #expect(assertions().isEmpty)
        try power.holdIdleSleep(IdleHold(keepsDisplayOn: false, coversLid: false))
        #expect(assertions() == [kIOPMAssertPreventUserIdleSystemSleep])
        try power.holdIdleSleep(IdleHold(keepsDisplayOn: true, coversLid: false))
        #expect(assertions() == [kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertPreventUserIdleSystemSleep])
        power.releaseIdleSleep()
        #expect(assertions().isEmpty)
    }

    @Test func `only a covered lid is announced to the other accounts`() throws {
        // The real Ricasso in the other account may be covering a closed lid right now. That must not change anything here.
        let isHeldAnyway = PowerRegistry.isLidHeld(exceptBy: getpid())
        let power = SystemPower()
        defer { power.releaseIdleSleep() }
        try power.holdIdleSleep(IdleHold(keepsDisplayOn: false, coversLid: false))
        #expect(PowerRegistry.isLidHeld(exceptBy: 0) == isHeldAnyway)
        try power.holdIdleSleep(IdleHold(keepsDisplayOn: false, coversLid: true))
        #expect(PowerRegistry.isLidHeld(exceptBy: 0))
        #expect(PowerRegistry.isLidHeld(exceptBy: getpid()) == isHeldAnyway)
        #expect(power.isLidHeldByOthers == isHeldAnyway)
    }

    @Test func `the state of the switch is read from the system, not from memory`() async {
        let shown = await Shell.run("/usr/bin/pmset", ["-g"])
        let line = shown.output.split(separator: "\n").first { $0.contains("SleepDisabled") }
        #expect(SystemPower().isSleepDisabled == (line?.contains("1") ?? false))
    }

    @Test func `a battery reads between nothing and full`() {
        guard let battery = BatteryWatcher.read() else { return }
        #expect((0...100).contains(battery.level))
    }

    // MARK: The guardian

    @Test(.timeLimit(.minutes(1))) func `the guardian waits for as long as the app lives, and wakes up when it is killed`() async throws {
        let app = Process()
        app.executableURL = URL(filePath: "/bin/sleep")
        app.arguments = ["60"]
        try app.run()
        let pid = app.processIdentifier
        let ended = Mutex(false)
        let watching = Task.detached {
            let end = SleepGuardian.waitForEnd(of: pid)
            ended.withLock { $0 = true }
            return end
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!ended.withLock { $0 })
        kill(pid, SIGKILL)
        #expect(await watching.value == .processEnded)
    }

    @Test(.timeLimit(.minutes(1))) func `logging out wakes the guardian while the app is still there`() async throws {
        // A signal nobody else uses: the ones for logging out would stay ignored in the test process.
        let watching = Task.detached { SleepGuardian.waitForEnd(of: 1, orSignals: [SIGUSR2]) }
        try await Task.sleep(for: .milliseconds(300))
        kill(getpid(), SIGUSR2)
        #expect(await watching.value == .signal(SIGUSR2))
        signal(SIGUSR2, SIG_DFL)
    }

    @Test func `the guardian believes the kernel and not the command`() {
        var isOff = true
        var flips = 0
        // The first two times the command says "done" and nothing happens.
        let isBack = SleepGuardian.giveSleepBack(isOff: { isOff }, flip: {
            flips += 1
            if flips == 3 { isOff = false }
        }, pause: { _ in })
        #expect(isBack)
        #expect(flips == 3)
    }

    @Test func `the guardian leaves a working Mac alone and gives up on a broken one`() {
        var flips = 0
        #expect(SleepGuardian.giveSleepBack(isOff: { false }, flip: { flips += 1 }, pause: { _ in }))
        #expect(flips == 0)
        var waited = 0.0
        #expect(!SleepGuardian.giveSleepBack(isOff: { true }, flip: { flips += 1 }, pause: { waited += $0 }))
        #expect(flips == 5)
        #expect(waited > 60)
    }

    @Test(.timeLimit(.minutes(1))) func `the guardian does not wait for an app that is already gone`() async throws {
        let app = Process()
        app.executableURL = URL(filePath: "/usr/bin/true")
        try app.run()
        app.waitUntilExit()
        let pid = app.processIdentifier
        #expect(await Task.detached { SleepGuardian.waitForEnd(of: pid) }.value == .processEnded)
    }

    /// Some end before the guardian looks, some while it does.
    @Test(.timeLimit(.minutes(2))) func `the guardian sees the end of every command it starts`() async throws {
        for _ in 0..<200 {
            let command = Process()
            command.executableURL = URL(filePath: "/usr/bin/true")
            try command.run()
            let pid = command.processIdentifier
            #expect(await Task.detached { SleepGuardian.waitForEnd(of: pid) }.value == .processEnded)
        }
    }

    @Test func `the app knows when it was started as a guardian`() {
        #expect(SleepGuardian.watchedProcess(in: ["Ricasso", SleepGuardian.flag, "123"]) == 123)
        #expect(SleepGuardian.watchedProcess(in: ["Ricasso"]) == nil)
        #expect(SleepGuardian.watchedProcess(in: ["Ricasso", SleepGuardian.flag]) == nil)
        #expect(SleepGuardian.watchedProcess(in: ["Ricasso", SleepGuardian.flag, "abc"]) == nil)
    }
}

@Suite struct ConsentTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "ricasso-consent-\(UUID().uuidString)").path

    @Test func `the rule allows two commands and nothing else`() {
        let consent = AdministratorConsent(userID: 502)
        #expect(consent.rule == "#502 ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1")
        #expect(!consent.rulePath.split(separator: "/").last!.contains("."))
        // The guardian runs exactly what the rule allows, word for word.
        #expect(consent.rule.contains(SleepGuardian.command.dropFirst(2).joined(separator: " ")))
    }

    @Test func `sudo itself finds the rule correct`() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ricasso-rule-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try "# Lets Ricasso turn sleep off and on. Nothing else.\n\(AdministratorConsent(userID: 502).rule)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o440], ofItemAtPath: file.path)
        let result = await Shell.run("/usr/sbin/visudo", ["-cf", file.path])
        #expect(result.status == 0, "\(result.output) \(result.errors)")
    }

    @Test(arguments: [AdministratorErrand.giveConsent, .withdrawConsent])
    func `both errands survive the trip through AppleScript`(errand: AdministratorErrand) {
        var error: NSDictionary?
        #expect(NSAppleScript(source: errand.source)?.compileAndReturnError(&error) == true, "\(String(describing: error))")
        #expect(AdministratorConsent.quoted("a \"b\" \\c") == "\"a \\\"b\\\" \\\\c\"")
    }

    @Test func `both scripts are valid for the shell`() async {
        let consent = AdministratorConsent()
        for script in [consent.installScript, consent.removeScript] {
            let shell = await Shell.run("/bin/sh", ["-n", "-c", script])
            #expect(shell.status == 0, "\(shell.errors)")
        }
    }

    @Test func `the app knows which errand it was started for`() {
        #expect(AdministratorErrand(arguments: ["Ricasso", "--ask-to-switch-sleep"]) == .giveConsent)
        #expect(AdministratorErrand(arguments: ["Ricasso"]) == nil)
        #expect(AdministratorErrand(arguments: ["Ricasso", "rm -rf /"]) == nil)
    }

    @Test func `the rule that is written is the rule that was meant`() async throws {
        // The same script without the parts that need root.
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let consent = AdministratorConsent(userID: getuid(), folder: folder)
        #expect(!consent.isGiven)
        let script = consent.installScript.replacingOccurrences(of: " -o root -g wheel", with: "")
        let result = await Shell.run("/bin/sh", ["-c", script])
        #expect(result.status == 0, "\(result.errors)")
        #expect(consent.isGiven)
        let written = try String(contentsOfFile: consent.rulePath, encoding: .utf8)
        #expect(written.split(separator: "\n").last.map(String.init) == consent.rule)
        #expect(try FileManager.default.attributesOfItem(atPath: consent.rulePath)[.posixPermissions] as? Int == 0o440)
    }

    @Test func `a rule sudo no longer accepts is asked for again`() {
        let consent = AdministratorConsent(userID: getuid(), folder: "/etc/sudoers.d")
        consent.isBroken = true
        #expect(!consent.isGiven)
    }
}

@Suite struct ShellTests {
    @Test func `a command that never answers is not waited for`() async {
        let start = ContinuousClock.now
        // Hours away from the limit, because a busy machine may take its time to notice.
        let result = await Shell.run("/bin/sleep", ["9999"], limit: 0.3)
        #expect(result.status == Shell.Result.noAnswer)
        #expect(ContinuousClock.now - start < .seconds(600))
    }

    @Test func `hundreds of commands in a row are all heard out`() async {
        for number in 0..<400 {
            #expect(await Shell.run("/bin/echo", ["\(number)"], limit: 60) == Shell.Result(status: 0, output: "\(number)"))
        }
    }

    /// A pipe holds 64 kilobytes. With more in it the command waits until somebody listens.
    @Test func `a command with a lot to say on both sides gets to its end`() async {
        let result = await Shell.run("/bin/sh", ["-c", "head -c 300000 /dev/zero | tr '\\0' e >&2; head -c 300000 /dev/zero | tr '\\0' o"], limit: 60)
        #expect(result.status == 0)
        #expect(result.output == String(repeating: "o", count: 300_000))
        #expect(result.errors == String(repeating: "e", count: 300_000))
    }

    @Test func `the answer comes with its words and its code`() async {
        let result = await Shell.run("/bin/sh", ["-c", "echo да; echo нет >&2; exit 7"])
        #expect(result == Shell.Result(status: 7, output: "да", errors: "нет"))
        #expect(await Shell.run("/no/such/command", []).status == -1)
    }
}
