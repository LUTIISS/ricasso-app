import Foundation
@testable import RicassoCore
import RicassoStandIns
import Testing

@Suite struct ProcessFamilyTests {
    let safari = OpenApp(app: AppReference(bundleID: "com.apple.Safari", name: "Safari"), pid: 10, path: "/Applications/Safari.app")
    let terminal = OpenApp(app: AppReference(bundleID: "com.apple.Terminal", name: "Терминал"), pid: 20, path: "/System/Applications/Utilities/Terminal.app")
    let editor = OpenApp(app: AppReference(bundleID: "com.example.editor", name: "Editor"), pid: 30, path: "/Applications/Editor.app")

    var rows: [ProcessRow] {
        [
            ProcessRow(pid: 10, path: "/Applications/Safari.app/Contents/MacOS/Safari"),
            ProcessRow(pid: 11, responsible: 10, path: "/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/WebContent"),
            ProcessRow(pid: 12, parent: 11, path: "/usr/bin/helper"),
            ProcessRow(pid: 20, path: "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
            ProcessRow(pid: 21, parent: 20, responsible: 20, path: "/bin/zsh", hasTerminal: true),
            ProcessRow(pid: 22, parent: 21, responsible: 20, path: "/usr/bin/vim", isFrozen: true, hasTerminal: true),
            ProcessRow(pid: 30, parent: 20, responsible: 20, path: "/Applications/Editor.app/Contents/MacOS/Editor"),
            ProcessRow(pid: 31, parent: 1, path: "/Applications/Editor.app/Contents/Frameworks/Editor Helper.app/Contents/MacOS/Editor Helper"),
        ]
    }

    func family(_ app: OpenApp) -> [Int32] { ProcessFamily.of(app, in: rows, openApps: [safari, terminal, editor]).map(\.pid) }

    @Test func `helpers, system services and their children belong to the app`() {
        #expect(family(safari) == [10, 11, 12])
        #expect(family(editor) == [30, 31])
    }

    @Test func `a command stopped by hand is not a frozen Terminal`() {
        #expect(family(terminal) == [20])
    }

    @Test func `processes that started each other in a circle do not hang the search`() {
        let circle = [ProcessRow(pid: 1, parent: 2, path: "/a"), ProcessRow(pid: 2, parent: 1, path: "/b")]
        let app = OpenApp(app: AppReference(bundleID: "a", name: "a"), pid: 1, path: "/A.app")
        #expect(ProcessFamily.of(app, in: circle, openApps: [app]).map(\.pid) == [1, 2])
    }
}

@Suite struct WarmUpTests {
    let freezer = StandInScene.Freezer()
    let warmUp: WarmUp

    init() {
        let freezer = freezer
        warmUp = WarmUp(find: { freezer.frozen }, wake: { freezer.wake($0) })
    }

    @Test func `the frozen ones are named, or counted when there are several`() {
        #expect(warmUp.words == "все живы")
        freezer.freeze("ru.keepcoder.Telegram")
        warmUp.refresh()
        #expect(warmUp.words == "замёрз Telegram")
        freezer.freeze("com.figma.Desktop")
        warmUp.refresh()
        #expect(warmUp.words == "замёрзли 2")
        #expect(warmUp.frozen.map(\.name) == ["Figma", "Telegram"])
    }

    @Test func `the key wakes the frozen ones and leaves the others alone`() async {
        freezer.freeze("com.figma.Desktop")
        warmUp.wakeAll()
        await warmUp.settled()
        #expect(freezer.woken.map(\.name) == ["Figma"])
        #expect(warmUp.frozen.isEmpty)
        #expect(warmUp.words == "разбудил Figma")
        warmUp.forgetOutcome()
        #expect(warmUp.words == "все живы")
    }

    @Test func `when nobody is frozen, nobody is disturbed`() {
        warmUp.wakeAll()
        #expect(freezer.woken.isEmpty)
        #expect(warmUp.words == "никто не замёрз")
    }

    @Test func `an app that does not wake up is not called awake`() async {
        freezer.freeze("com.figma.Desktop")
        let freezer = freezer
        let deaf = WarmUp(find: { freezer.frozen }, wake: { _ in })
        deaf.wakeAll()
        await deaf.settled()
        #expect(deaf.words == "Figma не просыпается")
    }

    @Test func `with no apps open the key has nothing to do`() {
        let empty = WarmUp()
        empty.wakeAll()
        #expect(empty.outcome == "никто не замёрз")
    }
}

@Suite struct FreezeWatchTests {
    let freezer = StandInScene.Freezer()
    let clock = StandInClock(now: Date(timeIntervalSinceReferenceDate: 0))

    /// Runs the watch for a while and returns the names it has told, a line for every time.
    func watch(_ body: (FreezeWatch) -> Void) -> [String] {
        var told: [String] = []
        let freezer = freezer
        let watch = FreezeWatch(warmUp: WarmUp(find: { freezer.frozen }, wake: { freezer.wake($0) }), now: { clock.now }) { told.append($0.map(\.name).joined(separator: ", ")) }
        body(watch)
        return told
    }

    func pass(_ seconds: TimeInterval, _ pressure: Vitals.Pressure, _ watch: FreezeWatch) {
        for _ in 0..<Int(seconds / 2) {
            clock.advance(by: 2)
            watch.memoryIs(pressure)
        }
    }

    @Test func `a frozen app is announced once, soon after it froze`() {
        #expect(watch { watch in
            pass(30, .critical, watch)
            freezer.freeze("com.figma.Desktop")
            pass(10, .critical, watch)
            pass(120, .critical, watch)
        } == ["Figma"])
    }

    @Test func `several apps at once make one announcement`() {
        #expect(watch { watch in
            freezer.freeze("com.figma.Desktop")
            freezer.freeze("ru.keepcoder.Telegram")
            pass(10, .warning, watch)
        } == ["Figma, Telegram"])
    }

    @Test func `an app that froze again is news again`() {
        #expect(watch { watch in
            freezer.freeze("com.figma.Desktop")
            pass(10, .critical, watch)
            freezer.wake([AppReference(bundleID: "com.figma.Desktop", name: "Figma")])
            pass(10, .critical, watch)
            freezer.freeze("com.figma.Desktop")
            pass(10, .critical, watch)
        } == ["Figma", "Figma"])
    }

    @Test func `with enough memory the processes are looked at once a minute`() {
        #expect(watch { watch in
            freezer.freeze("com.figma.Desktop")
            pass(58, .normal, watch)
        }.isEmpty)
        #expect(FreezeWatch.pause(at: .normal) == 60)
        #expect(FreezeWatch.pause(at: .warning) == 10)
    }

    @Test func `what was frozen before the start is not announced`() {
        freezer.freeze("com.figma.Desktop")
        #expect(watch { pass(120, .critical, $0) }.isEmpty)
    }
}

@Suite struct ConsumerTests {
    final class Table {
        var rows: [ProcessRow] = []
        var date = Date(timeIntervalSinceReferenceDate: 0)
    }

    let table = Table()
    let consumers: Consumers

    init() {
        let table = table
        consumers = Consumers(me: 501, cores: 10, now: { table.date }) { table.rows }
        table.rows = [
            ProcessRow(pid: 1, path: "/Applications/Big.app/Contents/MacOS/Big", processorTime: 10, memory: 300),
            ProcessRow(pid: 2, path: "/Applications/Big.app/Contents/Helpers/Helper.app/Contents/MacOS/Helper", processorTime: 5, memory: 200),
            ProcessRow(pid: 3, owner: 502, path: "/Applications/Big.app/Contents/MacOS/Big", processorTime: 1, memory: 400),
            ProcessRow(pid: 4, owner: 0, path: "/usr/libexec/logd", processorTime: 50, memory: 100),
            ProcessRow(pid: 5, responsible: 1, path: "/opt/homebrew/bin/node", hasTerminal: true, processorTime: 2, memory: 50),
        ]
    }

    @Test func `an app counts together with its helpers, but not across accounts`() async {
        await consumers.look()
        #expect(consumers.top(9).map(\.name) == ["Big", "Big", "logd", "node"])
        #expect(consumers.top(9).map(\.memory) == [500, 400, 100, 50])
        #expect(consumers.top(9).map(\.owner) == [.me, .anotherAccount, .system, .me])
        #expect(consumers.top(1)[0].processes == 2)
    }

    @Test func `the share of the processor is measured between two looks, of all cores`() async {
        await consumers.look()
        #expect(consumers.all.allSatisfy { $0.processor == 0 })
        table.date += 2
        table.rows[0].processorTime += 1
        table.rows[1].processorTime += 1
        table.rows[3].processorTime += 4
        consumers.order = .processor
        await consumers.look()
        #expect(consumers.top(2).map(\.name) == ["logd", "Big"])
        #expect(abs(consumers.top(2)[0].processor - 0.2) < 0.0001)
        #expect(abs(consumers.top(2)[1].processor - 0.1) < 0.0001)
    }

    @Test func `a process born between two looks counts with all it has spent`() async {
        await consumers.look()
        table.date += 2
        table.rows.append(ProcessRow(pid: 9, path: "/usr/bin/swift-frontend", processorTime: 8, memory: 1))
        consumers.order = .processor
        await consumers.look()
        #expect(consumers.top(1)[0].name == "swift-frontend")
        #expect(abs(consumers.top(1)[0].processor - 0.4) < 0.0001)
    }

    @Test func `what the list cannot explain is named, so that it adds up to the graph`() async {
        await consumers.look()
        // Before the second look nothing is known, and nothing is claimed.
        #expect(consumers.unexplained(of: 0.8) == 0)
        table.date += 2
        table.rows[0].processorTime += 4
        await consumers.look()
        #expect(abs(consumers.unexplained(of: 0.8) - 0.6) < 0.0001)
        #expect(consumers.unexplained(of: 0.1) == 0)
    }

    @Test func `after a break the old numbers do not count`() async {
        await consumers.look()
        consumers.forget()
        table.date += 3600
        table.rows[0].processorTime += 3000
        await consumers.look()
        #expect(consumers.all.allSatisfy { $0.processor == 0 })
    }

    @Test func `when the list does not come, the old one stays`() async {
        await consumers.look()
        table.rows = []
        await consumers.look()
        #expect(consumers.all.count == 4)
    }
}
