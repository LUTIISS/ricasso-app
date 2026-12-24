import Foundation
@testable import RicassoCore
import RicassoStandIns
import Testing

@Suite struct TraceRulesTests {
    static let chrome = InstalledApp(path: "/Applications/Google Chrome.app", bundleID: "com.google.Chrome", name: "Google Chrome", otherNames: ["Chrome"])
    static let canary = InstalledApp(path: "/Applications/Google Chrome Canary.app", bundleID: "com.google.Chrome.canary", name: "Google Chrome Canary")
    static let telegram = InstalledApp(path: "/Applications/Telegram.app", bundleID: "ru.keepcoder.Telegram", name: "Telegram", groups: ["6N38VWS5BX.ru.keepcoder.Telegram", "group.shared"])
    static let docker = InstalledApp(path: "/Applications/Docker.app", bundleID: "com.docker.docker", name: "Docker")
    static let notion = InstalledApp(path: "/Applications/Notion.app", bundleID: "notion.id", name: "Notion")
    static let storm = InstalledApp(path: "/Applications/WebStorm.app", bundleID: "com.jetbrains.WebStorm", name: "WebStorm")
    static let music = InstalledApp(path: "/Applications/Music.app", bundleID: "org.example.music", name: "Music")
    static let sound = InstalledApp(path: "/Applications/Sound.app", bundleID: "com.example.sound", name: "Sound", partIDs: ["net.vendor.extension", "com.apple.something"])

    func place(_ folder: String) -> TracePlace { TracePlace.all.first { $0.folder == folder }! }

    static let certain: TraceRules.Match? = .certain
    static func doubt(_ doubt: Trace.Doubt) -> TraceRules.Match? { .init(doubt: doubt) }

    func match(_ entry: String, _ folder: String, _ app: InstalledApp, among: [InstalledApp] = []) -> TraceRules.Match? {
        TraceRules(app: app, among: [app] + among).match(entry, in: place(folder))
    }

    @Test(arguments: [
        ("com.google.Chrome.plist", "Preferences"), ("com.google.chrome.savedState", "Saved Application State"), ("com.google.Chrome", "Caches"),
        ("com.google.Chrome.helper", "Caches"), ("com.google.Chrome.4E1C5D52-7E37-5D7D-9C6D-1A2B3C4D5E6F.plist", "Preferences/ByHost"),
        ("EQHXZ8M8AV.com.google.Chrome", "Group Containers"), ("group.com.google.Chrome", "Group Containers"),
    ])
    func `a file named after the identifier belongs to the app`(entry: String, folder: String) { #expect(match(entry, folder, Self.chrome) == Self.certain) }

    @Test(arguments: [
        ("com.google.Chromecast.plist", "Preferences"), ("com.google.drive.plist", "Preferences"), ("com.google", "Caches"), ("Google", "Application Support"),
        ("chrome", "Preferences"), ("Arc", "Application Support"), ("my.com.google.Chrome.plist", "Preferences"),
    ])
    func `a stranger's file does not`(entry: String, folder: String) { #expect(match(entry, folder, Self.chrome) == nil) }

    @Test func `the longer identifier wins`() {
        #expect(match("com.google.Chrome.canary.plist", "Preferences", Self.chrome, among: [Self.canary]) == nil)
        #expect(match("com.google.Chrome.canary.plist", "Preferences", Self.canary, among: [Self.chrome]) == Self.certain)
        // Without Canary on the disk the file is an orphan of the same family.
        #expect(match("com.google.Chrome.canary.plist", "Preferences", Self.chrome) == Self.certain)
    }

    @Test func `what another copy of the app still needs is not chosen`() {
        var copy = Self.telegram
        copy.path = "/Applications/Telegram 2.app"
        #expect(match("ru.keepcoder.Telegram.plist", "Preferences", Self.telegram, among: [copy]) == Self.doubt(.shared("Telegram")))
        #expect(match("Telegram", "Application Support", Self.telegram, among: [copy]) == Self.doubt(.shared("Telegram")))
        // A copy outside of the folders for apps, for example a build of one's own.
        var built = Self.telegram
        built.copies = ["/Users/me/Projects/telegram/dist/Telegram.app"]
        #expect(match("ru.keepcoder.Telegram.plist", "Preferences", built) == Self.doubt(.shared("/Users/me/Projects/telegram/dist/Telegram.app")))
    }

    @Test func `a shared folder names the other app that uses it`() {
        #expect(match("group.shared", "Group Containers", Self.telegram) == Self.certain)
        var relative = Self.docker
        relative.groups = ["group.shared"]
        #expect(match("group.shared", "Group Containers", Self.telegram, among: [relative]) == Self.doubt(.shared("Docker")))
        let handler = InstalledApp(path: "/H.app", bundleID: "com.example.handler", name: "Handler", otherNames: ["Telegram"])
        #expect(match("Telegram", "Application Support", Self.telegram, among: [handler]) == Self.doubt(.shared("Handler")))
    }

    @Test func `a name counts as a whole and only where names are used`() {
        #expect(match("Telegram", "Application Support", Self.telegram) == Self.certain)
        #expect(match("telegram", "Caches", Self.telegram) == Self.certain)
        #expect(match("Telegram", "Preferences", Self.telegram) == nil)
        #expect(match("Telegraph", "Application Support", Self.telegram) == nil)
        #expect(match("Telegram.plist", "LaunchDaemons", Self.telegram) == Self.certain)
        #expect(match("Telegram Helper.plist", "LaunchDaemons", Self.telegram) == nil)
    }

    @Test func `what only begins like the name is left to the person`() {
        #expect(match("Docker Files", "Application Support", Self.docker) == Self.doubt(.resemblance))
        #expect(match("Dockerfile", "Application Support", Self.docker) == nil)
        let other = InstalledApp(path: "/Applications/Docker Files.app", bundleID: "com.example.dd", name: "Docker Files")
        #expect(match("Docker Files", "Application Support", Self.docker, among: [other]) == nil)
    }

    @Test func `folders of macOS are safe from an app with the same name`() {
        #expect(match("Music", "Application Support", Self.music) == nil)
        #expect(match("com.apple.Music", "Caches", Self.music) == nil)
        for name in ["MobileSync", "AddressBook", "Dock", "com.apple.TCC", "group.com.apple.notes", "group.is.workflow.shortcuts", ".GlobalPreferences.plist", "ByHost", "GeoServices", "Mobile\u{17F}ync"] {
            #expect(TraceRules.isOfMacOS(name), "\(name)")
        }
        #expect(!TraceRules.isOfMacOS("com.applepie.app"))
    }

    @Test func `a short identifier matches whole, never as a beginning`() {
        #expect(match("notion.id.plist", "Preferences", Self.notion) == Self.certain)
        #expect(match("notion.id", "Caches", Self.notion) == Self.certain)
        #expect(match("notion.id.something.else", "Preferences", Self.notion) == nil)
        #expect(match("notion.id.something.else", "Caches", Self.notion) == Self.doubt(.resemblance))
    }

    @Test func `extensions bring their own files, parts made by Apple do not`() {
        #expect(match("net.vendor.extension", "Containers", Self.sound) == Self.certain)
        #expect(match("com.apple.something.plist", "Preferences", Self.sound) == nil)
    }

    @Test func `crash reports are recognized by the name in front`() {
        #expect(match("Telegram-2025-12-20-183045.ips", "Logs/DiagnosticReports", Self.telegram) == Self.certain)
        #expect(match("Telegram_4E1C5D52-7E37.plist", "Application Support/CrashReporter", Self.telegram) == Self.certain)
        #expect(match("Google Chrome Helper (Renderer)_4E1C5D52-7E37.plist", "Application Support/CrashReporter", Self.chrome) == Self.certain)
        #expect(match("Telegraph-2025-12-20-183045.ips", "Logs/DiagnosticReports", Self.telegram) == nil)
    }

    // MARK: Vendors

    func inside(_ vendor: String, _ entry: String, _ app: InstalledApp, among: [InstalledApp] = [], in folder: String = "Application Support") -> TraceRules.Match? {
        TraceRules(app: app, among: [app] + among).match(entry, insideVendor: vendor, in: place(folder))
    }

    @Test func `inside the folder of a vendor only the app's own folder is taken`() {
        let rules = TraceRules(app: Self.chrome, among: [Self.chrome])
        #expect(rules.isVendor("Google"))
        #expect(!rules.isVendor("Microsoft"))
        #expect(!TraceRules(app: Self.telegram, among: []).isVendor("Telegram"))
        #expect(inside("Google", "Chrome", Self.chrome) == Self.certain)
        #expect(inside("Google", "DriveFS", Self.chrome) == nil)
    }

    @Test func `the short name means nothing outside of the vendor's folder`() {
        let home = InstalledApp(path: "/Applications/Home Assistant.app", bundleID: "io.robbie.HomeAssistant", name: "Home Assistant")
        #expect(match("Assistant", "Logs", home) == nil)
        #expect(match("Chrome", "Application Support", InstalledApp(path: "/C.app", bundleID: "com.google.Chrome", name: "Google Chrome")) == nil)
    }

    @Test func `the settings of Lightroom Classic are not Lightroom's`() {
        let cloud = InstalledApp(path: "/Applications/Adobe Lightroom.app", bundleID: "com.adobe.lightroomCC", name: "Adobe Lightroom")
        let classic = InstalledApp(path: "/Applications/Adobe Lightroom Classic.app", bundleID: "com.adobe.LightroomClassicCC7", name: "Adobe Lightroom Classic")
        #expect(inside("Adobe", "Lightroom", cloud, among: [classic]) == Self.doubt(.shared("Adobe Lightroom Classic")))
        #expect(inside("Adobe", "Lightroom", cloud) == Self.certain)
    }

    @Test func `folders with a version in the name belong to the app`() {
        #expect(TraceRules(app: Self.storm, among: [Self.storm]).isVendor("JetBrains"))
        #expect(inside("JetBrains", "WebStorm2025.3", Self.storm) == Self.certain)
        #expect(inside("JetBrains", "IntelliJIdea2025.3", Self.storm) == nil)
    }

    // MARK: What cannot be made again

    @Test func `databases, virtual machines and the history of edits are left to the person`() {
        let postgres = InstalledApp(path: "/Applications/Postgres.app", bundleID: "com.postgresapp.Postgres2", name: "Postgres")
        let toolbox = InstalledApp(path: "/Applications/JetBrains Toolbox.app", bundleID: "com.jetbrains.toolbox", name: "JetBrains Toolbox")
        let bear = InstalledApp(path: "/Applications/Bear.app", bundleID: "net.shinyfrog.bear", name: "Bear", groups: ["9K33E3U3T4.net.shinyfrog.bear"])
        #expect(match("Postgres", "Application Support", postgres) == Self.doubt(.precious))
        #expect(match("com.docker.docker", "Containers", Self.docker) == Self.doubt(.precious))
        #expect(match("9K33E3U3T4.net.shinyfrog.bear", "Group Containers", bear) == Self.doubt(.precious))
        #expect(inside("JetBrains", "Toolbox", toolbox) == Self.doubt(.precious))
        #expect(inside("JetBrains", "WebStorm2025.3", Self.storm, in: "Caches") == Self.doubt(.precious))
        // The settings of the same app are only settings.
        #expect(match("com.docker.docker.plist", "Preferences", Self.docker) == Self.certain)
        #expect(match("com.docker.docker", "Caches", Self.docker) == Self.certain)
    }

    // MARK: Leftovers

    @Test(arguments: [
        ("com.colliderli.iina.plist", "com.colliderli.iina"), ("org.videolan.vlc", "org.videolan.vlc"), ("com.foo.bar.savedState", "com.foo.bar"),
        ("6N38VWS5BX.ru.keepcoder.Telegram", "ru.keepcoder.Telegram"), ("com.foo.bar.4E1C5D52-7E37-5D7D-9C6D-1A2B3C4D5E6F.plist", "com.foo.bar"),
    ])
    func `an orphan is called by the identifier of its app`(entry: String, id: String) { #expect(Leftovers.identifier(in: entry) == id) }

    @Test(arguments: ["com.apple.dock.plist", "group.com.apple.notes", "group.is.workflow.shortcuts", "org.cups.printers.plist", "com.oracle.java.JavaAppletPlugin.plist", "Google", "com.foo", "My File.com.foo.bar", "loginwindow.plist", "a.b.c", "com..foo.bar", ".GlobalPreferences.plist"])
    func `files of macOS and files without an identifier are nobody's orphans`(entry: String) { #expect(Leftovers.identifier(in: entry) == nil) }
}

@Suite struct ProgramsTests {
    let disk = StandInPrograms()
    let programs: Programs
    let sketch = "/Applications/Sketch.app"
    let library = "/Users/demo/Library/"

    init() { programs = Programs(system: disk) }

    func open(_ path: String) async throws {
        await programs.load()
        await programs.select(try #require(programs.apps.first { $0.path == path }))
        await programs.measured()
    }

    @Test func `an app nobody knows the last use of is not offered first`() async {
        disk.apps[1].lastUsed = nil
        await programs.load()
        programs.order = .lastUsed
        #expect(programs.visibleApps.last?.name == "Figma")
    }

    @Test func `the largest come first, then the longest unopened`() async {
        await programs.load()
        await programs.measured()
        #expect(programs.visibleApps.prefix(2).map(\.name) == ["Xcode", "Google Chrome"])
        programs.order = .lastUsed
        #expect(programs.visibleApps.first?.name == "Sketch")
        programs.order = .name
        #expect(programs.visibleApps.first?.name == "Figma")
        programs.query = "chrome"
        #expect(programs.visibleApps.map(\.name) == ["Google Chrome"])
    }

    @Test func `everything certain is chosen, a resemblance is not`() async throws {
        try await open(sketch)
        #expect(programs.traces.count == 7)
        #expect(programs.chosen.count == 6)
        #expect(!programs.isChosen(library + "Application Support/Sketch Mirror"))
        #expect(programs.chosenSize == 1_815_960_000)
    }

    @Test func `the sizes of the apps are found even when one was opened right away`() async throws {
        try await open(sketch)
        #expect(programs.sizes["/Applications/Xcode.app"] == 5_480_000_000)
    }

    @Test func `with the window closed no folder is read, and nothing is forgotten`() async {
        var read: [String] = []
        disk.duringMeasuring = { [programs] path in
            read.append(path)
            // Closed in the middle of the second app.
            if read.count == 2 { programs.isWatched = false }
        }
        await programs.load()
        await programs.measured()
        #expect(read.count == 2)
        #expect(programs.sizes.count == 1)
        programs.isWatched = true
        await programs.measured()
        // The one that was cut short is read once more, from the beginning.
        #expect(read.count == disk.apps.count + 1)
        #expect(Set(programs.sizes.keys) == Set(disk.apps.map(\.path)))
    }

    @Test func `closed and opened again at once, the window does not wait for its sizes in vain`() async {
        disk.duringMeasuring = { [programs] _ in
            programs.isWatched = false
            programs.isWatched = true
        }
        await programs.load()
        for _ in 0..<50 where programs.sizes.count < disk.apps.count { await programs.measured() }
        disk.duringMeasuring = { _ in }
        for _ in 0..<50 where programs.sizes.count < disk.apps.count { await programs.measured() }
        #expect(programs.sizes.count == disk.apps.count)
    }

    @Test func `only what is chosen goes, and the app leaves the list`() async throws {
        try await open(sketch)
        programs.toggle([library + "Preferences/com.bohemiancoding.sketch3.plist"])
        await programs.removeChosen()
        #expect(disk.trashed.count == 5)
        #expect(!disk.trashed.contains(library + "Preferences/com.bohemiancoding.sketch3.plist"))
        #expect(!programs.apps.contains { $0.path == sketch })
        #expect(programs.lastRemoval?.moves.count == 5)
        #expect(programs.lastRemoval?.freed == 1_815_948_000)
        #expect(programs.sizes[sketch] == nil)
        #expect(programs.chosen.isEmpty)
    }

    @Test func `an open app is closed before its files go`() async throws {
        disk.running = [sketch]
        try await open(sketch)
        #expect(programs.hasToClose)
        await programs.removeChosen()
        #expect(disk.closed == [sketch])
        #expect(disk.trashed.contains(sketch))
    }

    @Test func `whatever is clicked while the app closes, only what was chosen goes`() async throws {
        disk.running = [sketch]
        disk.closing = .milliseconds(60)
        try await open(sketch)
        let chosen = programs.chosen
        let figma = try #require(programs.apps.first { $0.name == "Figma" })
        async let removal: Void = programs.removeChosen()
        try await Task.sleep(for: .milliseconds(15))
        #expect(programs.isWorking)
        await programs.select(figma)
        await programs.open(.caches)
        programs.toggle([library + "Caches/com.spotify.client"])
        await programs.undo()
        await removal
        #expect(disk.closed == [sketch])
        #expect(Set(disk.trashed) == chosen)
        #expect(programs.section == .apps)
    }

    @Test func `a search that ends late does not put its check marks into another section`() async throws {
        await programs.load()
        let app = try #require(programs.apps.first { $0.path == sketch })
        disk.delay = .milliseconds(30)
        async let search: Void = programs.select(app)
        try await Task.sleep(for: .milliseconds(5))
        disk.delay = nil
        await programs.open(.caches)
        await search
        #expect(programs.section == .caches)
        #expect(programs.chosen.isEmpty)
        await programs.removeChosen()
        #expect(disk.trashed.isEmpty)
    }

    @Test func `check marks taken away by hand stay away after a visit to another section`() async throws {
        try await open(sketch)
        programs.toggle([library + "Logs/Sketch"])
        await programs.open(.leftovers)
        await programs.open(.apps)
        #expect(!programs.isChosen(library + "Logs/Sketch"))
        #expect(programs.chosen.count == 5)
    }

    @Test func `a folder with many gigabytes loses its check mark, with a reason`() async throws {
        let data = library + "Application Support/com.bohemiancoding.sketch3"
        disk.sizes[data] = 3_000_000_000
        try await open(sketch)
        #expect(!programs.isChosen(data))
        #expect(programs.traces.first { $0.path == data }?.doubt == .precious)
        // Once a person has decided, it stays decided.
        programs.toggle([data])
        #expect(programs.isChosen(data))
    }

    @Test func `the button does not pretend to know a size macOS keeps to itself`() async throws {
        disk.sizes[library + "Group Containers/WUGMZZ5K46.com.bohemiancoding.sketch3"] = nil
        try await open(sketch)
        #expect(!programs.isChosenSizeWhole)
    }

    @Test func `an app opened after it was chosen is noticed`() async throws {
        try await open(sketch)
        #expect(!programs.hasToClose)
        disk.running = [sketch]
        programs.lookWhetherOpen()
        #expect(programs.hasToClose)
    }

    @Test func `an app installed a minute ago has its say about shared files`() async throws {
        await programs.load()
        disk.apps.append(InstalledApp(path: "/Applications/New.app", bundleID: "com.example.new", name: "New"))
        await programs.select(try #require(programs.apps.first { $0.path == sketch }))
        #expect(disk.lastNeighbours.contains("New"))
    }

    @Test func `an old size is found anew`() async throws {
        let clock = StandInClock(now: .now)
        let programs = Programs(system: disk, now: { clock.now })
        await programs.load()
        await programs.measured()
        disk.sizes["/Applications/Figma.app"] = 700_000_000
        await programs.load()
        await programs.measured()
        #expect(programs.sizes["/Applications/Figma.app"] == 512_000_000)
        clock.advance(by: Programs.freshness)
        await programs.load()
        await programs.measured()
        #expect(programs.sizes["/Applications/Figma.app"] == 700_000_000)
    }

    @Test func `an app that does not close keeps all of its files`() async throws {
        disk.running = [sketch]
        disk.stubborn = "Sketch не закрывается."
        try await open(sketch)
        await programs.removeChosen()
        #expect(disk.trashed.isEmpty)
        #expect(programs.refusal == "Sketch не закрывается.")
        #expect(programs.chosen.count == 6)
    }

    @Test func `a part of macOS is refused even when it is chosen by hand`() async throws {
        try await open("/Applications/Safari.app")
        #expect(programs.chosen.isEmpty)
        programs.toggle(["/Applications/Safari.app"])
        await programs.removeChosen()
        #expect(disk.trashed.isEmpty)
        #expect(programs.refusal?.contains("часть macOS") == true)
        // Nor are its files, when only they are chosen.
        programs.dismissResult()
        programs.toggle(["/Applications/Safari.app", library + "Caches/anything"])
        programs.toggle(["/Applications/Safari.app"])
        await programs.removeChosen()
        #expect(disk.trashed.isEmpty)
    }

    @Test func `what macOS does not let go stays on the list and is counted`() async throws {
        disk.locked = [library + "Logs/Sketch"]
        try await open(sketch)
        await programs.removeChosen()
        #expect(programs.lastRemoval?.stayed == [library + "Logs/Sketch"])
        #expect(programs.lastRemoval?.problem != nil)
        #expect(programs.traces.contains { $0.path == library + "Logs/Sketch" })
    }

    @Test func `undo puts everything back and opens the app again`() async throws {
        try await open(sketch)
        await programs.removeChosen()
        await programs.undo()
        #expect(disk.trashed.isEmpty)
        #expect(programs.selected?.path == sketch)
        #expect(programs.traces.count == 7)
        #expect(programs.lastRemoval == nil)
        #expect(programs.refusal == nil)
    }

    @Test func `what belongs to the administrator comes back at the second press, with the password`() async throws {
        disk.foreign = [sketch]
        try await open(sketch)
        await programs.removeChosen()
        await programs.undo()
        #expect(disk.trashed == [sketch])
        #expect(programs.lastRemoval?.needsPassword == true)
        #expect(programs.lastRemoval?.moves.map(\.from) == [sketch])
        // Dismissed, and still not lost.
        disk.isPasswordGiven = false
        await programs.undo()
        #expect(disk.trashed == [sketch])
        #expect(programs.lastRemoval?.moves.map(\.from) == [sketch])
        disk.isPasswordGiven = true
        await programs.undo()
        #expect(disk.trashed.isEmpty)
        #expect(programs.lastRemoval == nil)
    }

    @Test func `what is not in the Trash any more is not promised`() async throws {
        try await open(sketch)
        await programs.removeChosen()
        disk.emptied = [library + "Logs/Sketch"]
        await programs.undo()
        #expect(programs.refusal == "В Корзине уже нет: Sketch.")
        #expect(programs.lastRemoval == nil)
    }

    @Test func `a refused removal does not take away the way back from the one before`() async throws {
        try await open(sketch)
        await programs.removeChosen()
        let before = programs.lastRemoval
        let figma = "/Applications/Figma.app"
        disk.locked = Set(disk.traces[figma]!.map(\.path))
        await programs.select(try #require(programs.apps.first { $0.path == figma }))
        await programs.removeChosen()
        #expect(programs.refusal != nil)
        #expect(programs.lastRemoval == before)
    }

    @Test func `the way back stays open while other apps are looked at`() async throws {
        try await open(sketch)
        await programs.removeChosen()
        await programs.select(try #require(programs.apps.first { $0.name == "Figma" }))
        #expect(programs.lastRemoval != nil)
    }

    @Test func `the files of the app clicked last are shown, however slow the disk is`() async throws {
        await programs.load()
        let (first, second) = (try #require(programs.apps.first { $0.name == "Sketch" }), try #require(programs.apps.first { $0.name == "Figma" }))
        disk.delay = .milliseconds(30)
        async let slow: Void = programs.select(first)
        try await Task.sleep(for: .milliseconds(5))
        disk.delay = nil
        await programs.select(second)
        await slow
        #expect(programs.selected?.name == "Figma")
        #expect(programs.traces.contains { $0.path == library + "Application Support/Figma" })
        #expect(!programs.chosen.contains(sketch))
    }

    @Test func `another section starts with nothing chosen`() async throws {
        try await open(sketch)
        await programs.open(.leftovers)
        #expect(programs.chosen.isEmpty)
        #expect(programs.leftovers.map(\.id) == ["com.colliderli.iina", "com.example.radio", "org.videolan.vlc"])
        programs.toggle(programs.leftovers[0].traces.map(\.path))
        await programs.removeChosen()
        #expect(disk.trashed.count == 2)
        #expect(programs.leftovers.map(\.id) == ["com.example.radio", "org.videolan.vlc"])
        await programs.open(.caches)
        #expect(programs.caches.count == 5)
        await programs.open(.apps)
        #expect(programs.chosen.count == 6)
    }

    @Test func `a folder is not moved twice together with what is inside of it`() {
        #expect(Programs.withoutNested(["/a/b", "/a", "/ab", "/a/b/c"]) == ["/a", "/ab"])
    }
}
