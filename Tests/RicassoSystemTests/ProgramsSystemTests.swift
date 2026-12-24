import Darwin
import Foundation
import RicassoCore
import RicassoStandIns
@testable import RicassoSystem
import Testing

/// A disk made up in a temporary folder. The real Library and the real Trash are never touched.
@Suite struct ProgramsOnDiskTests {
    let root: String
    var home: String { root + "/Users/me" }
    var shared: String { root + "/Library" }
    var apps: String { root + "/Applications" }
    var trash: String { root + "/Trash" }

    init() throws {
        // `/tmp` is a link, and the walk through a folder does not follow links.
        root = NSTemporaryDirectory() + "ricasso-\(UUID().uuidString)"
        for folder in ["/Users/me/Library", "/Library", "/Applications", "/Trash"] { try FileManager.default.createDirectory(atPath: root + folder, withIntermediateDirectories: true) }
    }

    func clean() {
        // Some tests take the right to write away from their own folders.
        if let all = FileManager.default.enumerator(atPath: root) { for case let path as String in all { chmod(root + "/" + path, 0o755) } }
        try? FileManager.default.removeItem(atPath: root)
    }

    /// What the hands of the disk have done, and what they answer.
    final class Notes {
        var processes: [ProcessRow] = []
        /// In the order they went, every call on its own.
        var recycled: [[String]] = []
        var launchctl: [[String]] = []
        var administrator: [[TrashResult.Move]] = []
        /// macOS does not let these go, as after a dismissed password dialog.
        var locked: Set<String> = []
        nonisolated(unsafe) var copies: [String: [String]] = [:]
        nonisolated(unsafe) var accounts = 1
    }

    let notes = Notes()

    func write(_ path: String, bytes: Int = 10) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: URL(filePath: path))
    }

    @discardableResult
    func makeApp(_ name: String, _ id: String, in folder: String? = nil, extra: [String: Any] = [:]) throws -> String {
        let path = (folder ?? apps) + "/\(name).app"
        try writeInfo(["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleShortVersionString": "1.2"].merging(extra) { $1 }, at: path)
        return path
    }

    func writeInfo(_ info: [String: Any], at bundle: String) throws {
        try FileManager.default.createDirectory(atPath: bundle + "/Contents", withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(filePath: bundle + "/Contents/Info.plist"))
    }

    /// Moves things for real, only into a Trash of its own.
    func disk() -> ProgramsOnDisk {
        let (trash, notes) = (home + "/.Trash", notes)
        try? FileManager.default.createDirectory(atPath: trash, withIntermediateDirectories: true)
        return ProgramsOnDisk(home: home, shared: shared, appFolders: [apps, home + "/Applications"], hands: .init(
            recycle: { urls in
                notes.recycled.append(urls.map { $0.path(percentEncoded: false) })
                var moved: [URL: URL] = [:]
                for (index, url) in urls.enumerated() where !notes.locked.contains(url.path(percentEncoded: false)) {
                    let place = URL(filePath: trash + "/\(notes.recycled.count)-\(index)-" + url.lastPathComponent)
                    if (try? FileManager.default.moveItem(at: url, to: place)) != nil { moved[url] = place }
                }
                return (moved, moved.count < urls.count ? "не вышло" : nil)
            },
            putBackAsAdministrator: { moves in
                notes.administrator.append(moves)
                for move in moves {
                    chmod(move.to, 0o755)
                    try? FileManager.default.moveItem(atPath: move.to, toPath: move.from)
                }
                return true
            },
            launchctl: { notes.launchctl.append($0) }, processes: { notes.processes }, copies: { notes.copies[$0] ?? [] }, accounts: { notes.accounts }, ownID: "com.sergeyaik.ricasso"
        ))
    }

    // MARK: Apps

    @Test func `apps are found in folders too, with their names and parts`() async throws {
        defer { clean() }
        try makeApp("Player", "com.example.player", extra: ["CFBundleExecutable": "player-bin"])
        try makeApp("Tool", "com.example.tool", in: apps + "/Utilities")
        try makeApp("Mine", "com.example.mine", in: home + "/Applications")
        try writeInfo(["CFBundleIdentifier": "com.example.player.share"], at: apps + "/Player.app/Contents/PlugIns/Share.appex")
        try write(apps + "/notes.txt")
        let found = await disk().installedApps()
        #expect(found.map(\.name) == ["Player", "Tool", "Mine"])
        #expect(found[0].otherNames.contains("player-bin"))
        #expect(found[0].partIDs == ["com.example.player.share"])
        #expect(found[0].version == "1.2")
        #expect(found[0].refusal == nil)
    }

    @Test func `an iPhone app sits one level deeper and is found as well`() async throws {
        defer { clean() }
        let inner = apps + "/Phone.app/Wrapper/Inner.app"
        try FileManager.default.createDirectory(atPath: inner, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.phone"], format: .xml, options: 0).write(to: URL(filePath: inner + "/Info.plist"))
        #expect(await disk().installedApps().map(\.bundleID) == ["com.example.phone"])
    }

    @Test func `a folder that is only a link is not entered`() async throws {
        defer { clean() }
        try makeApp("Far", "com.example.far", in: root + "/Elsewhere")
        try FileManager.default.createSymbolicLink(atPath: apps + "/Linked", withDestinationPath: root + "/Elsewhere")
        #expect(await disk().installedApps().isEmpty)
    }

    @Test func `Safari is a part of macOS, and Ricasso does not remove itself`() async throws {
        defer { clean() }
        #expect(ProgramsOnDisk.refusal(path: "/Applications/Safari.app", id: "com.apple.Safari", ownID: nil) != nil)
        #expect(ProgramsOnDisk.refusal(path: "/nowhere.app", id: "com.example.app", ownID: "com.sergeyaik.ricasso") == nil)
        try makeApp("Ricasso", "com.sergeyaik.ricasso")
        let settings = home + "/Library/Preferences/com.sergeyaik.ricasso.plist"
        try write(settings)
        let disk = disk()
        #expect(try #require(await disk.installedApps().first).refusal != nil)
        // Whatever the interface thinks of it.
        let result = await disk.moveToTrash([apps + "/Ricasso.app", settings])
        #expect(result.moves.isEmpty && notes.recycled.isEmpty)
        #expect(FileManager.default.fileExists(atPath: settings))
    }

    @Test func `another copy of an app is known, a thrown away one does not count`() async throws {
        defer { clean() }
        let path = try makeApp("Echo", "com.example.echo")
        let built = try makeApp("Echo", "com.example.echo", in: root + "/Projects/dist")
        let thrown = try makeApp("Echo", "com.example.echo", in: home + "/.Trash")
        notes.copies = ["com.example.echo": [path, built, thrown, root + "/gone/Echo.app"]]
        notes.accounts = 2
        let disk = disk()
        let app = try #require(await disk.installedApps().first)
        #expect(app.copies == [built])
        #expect(app.isForEverybody)
        try write(home + "/Library/Application Support/Echo/recordings")
        let traces = await disk.traces(of: app, among: [app])
        #expect(traces.map(\.doubt) == [nil, .shared(built)])
        // What lies in the own folder for apps is nobody else's.
        try makeApp("Mine", "com.example.mine", in: home + "/Applications")
        #expect(await disk.installedApps().map(\.isForEverybody) == [true, false])
    }

    // MARK: Files

    @Test func `everything an app has left is found, and nothing else`() async throws {
        defer { clean() }
        try makeApp("Google Chrome", "com.google.Chrome")
        try makeApp("Drive", "com.google.drivefs")
        let library = home + "/Library/"
        for path in [
            "Application Support/Google/Chrome/Default/History", "Application Support/Google/DriveFS/db", "Caches/com.google.Chrome/data", "Preferences/com.google.Chrome.plist",
            "Preferences/com.google.drivefs.plist", "Preferences/ByHost/com.google.Chrome.4E1C5D52-7E37-5D7D-9C6D-1A2B3C4D5E6F.plist", "Saved Application State/com.google.Chrome.savedState/window",
            "Application Support/Firefox/profile", "Logs/DiagnosticReports/Google Chrome-2025-12-20-183045.ips",
        ] { try write(library + path) }
        // Would ask for a password, and is not worth it.
        try write(shared + "/Logs/DiagnosticReports/Google Chrome-2025-12-20-183045.ips")
        try write(shared + "/LaunchDaemons/com.google.Chrome.updater.plist")

        let disk = disk()
        let installed = await disk.installedApps()
        let traces = await disk.traces(of: try #require(installed.first { $0.bundleID == "com.google.Chrome" }), among: installed)
        #expect(traces.first == Trace(path: apps + "/Google Chrome.app", kind: .app))
        #expect(Set(traces.dropFirst().map { $0.path.replacingOccurrences(of: root, with: "") }) == [
            "/Users/me/Library/Application Support/Google/Chrome", "/Users/me/Library/Caches/com.google.Chrome", "/Users/me/Library/Preferences/com.google.Chrome.plist",
            "/Users/me/Library/Preferences/ByHost/com.google.Chrome.4E1C5D52-7E37-5D7D-9C6D-1A2B3C4D5E6F.plist", "/Users/me/Library/Saved Application State/com.google.Chrome.savedState",
            "/Users/me/Library/Logs/DiagnosticReports/Google Chrome-2025-12-20-183045.ips", "/Library/LaunchDaemons/com.google.Chrome.updater.plist",
        ])
    }

    @Test func `the way into the Trash and back leaves everything as it was`() async throws {
        defer { clean() }
        let app = try makeApp("Player", "com.example.player")
        let settings = home + "/Library/Preferences/com.example.player.plist"
        try write(settings, bytes: 77)
        let disk = disk()
        let result = await disk.moveToTrash([settings, app])
        #expect(result.problem == nil)
        #expect(result.moves.map(\.from) == [app, settings])
        #expect(!FileManager.default.fileExists(atPath: app) && !FileManager.default.fileExists(atPath: settings))
        // The folder may be gone as well by then.
        try FileManager.default.removeItem(atPath: home + "/Library/Preferences")
        #expect(await disk.putBack(result.moves, asAdministrator: false).isEmpty)
        #expect(FileManager.default.contents(atPath: settings)?.count == 77)
        #expect(FileManager.default.fileExists(atPath: app + "/Contents/Info.plist"))
        #expect(notes.administrator.isEmpty)
    }

    @Test func `when the app stays, so do its files`() async throws {
        defer { clean() }
        let app = try makeApp("Player", "com.example.player")
        let settings = home + "/Library/Preferences/com.example.player.plist"
        try write(settings)
        // The password dialog was dismissed.
        notes.locked = [app]
        let result = await disk().moveToTrash([settings, app])
        #expect(result.moves.isEmpty)
        #expect(result.problem?.contains("файлы не тронуты") == true)
        #expect(notes.recycled == [[app]])
        #expect(FileManager.default.fileExists(atPath: settings))
    }

    @Test func `what belongs to somebody else comes back with the password`() async throws {
        defer { clean() }
        let app = try makeApp("Player", "com.example.player")
        let disk = disk()
        let result = await disk.moveToTrash([app])
        // A folder nobody but its owner may move.
        chmod(result.moves[0].to, 0o555)
        #expect(await disk.putBack(result.moves, asAdministrator: false) == [.init(move: result.moves[0], reason: .denied)])
        #expect(!FileManager.default.fileExists(atPath: app))
        #expect(await disk.putBack(result.moves, asAdministrator: true).isEmpty)
        #expect(FileManager.default.fileExists(atPath: app))
        #expect(notes.administrator == [result.moves])
    }

    @Test func `what cannot be put back says why, and nothing is overwritten`() async throws {
        defer { clean() }
        let settings = home + "/Library/Preferences/com.example.player.plist"
        try write(settings, bytes: 10)
        let disk = disk()
        let move = try #require(await disk.moveToTrash([settings]).moves.first)
        try write(settings, bytes: 99)
        #expect(await disk.putBack([move], asAdministrator: false) == [.init(move: move, reason: .occupied)])
        #expect(FileManager.default.contents(atPath: settings)?.count == 99)
        try FileManager.default.removeItem(atPath: move.to)
        #expect(await disk.putBack([move], asAdministrator: false) == [.init(move: move, reason: .gone)])
    }

    @Test func `a background task is stopped after its file has gone, and started when it is back`() async throws {
        defer { clean() }
        let agent = home + "/Library/LaunchAgents/com.example.player.agent.plist"
        try FileManager.default.createDirectory(atPath: home + "/Library/LaunchAgents", withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["Label": "com.example.player.agent"], format: .xml, options: 0).write(to: URL(filePath: agent))
        let disk = disk()
        notes.locked = [agent]
        _ = await disk.moveToTrash([agent])
        #expect(notes.launchctl.isEmpty)
        notes.locked = []
        let result = await disk.moveToTrash([agent])
        #expect(notes.launchctl == [["bootout", "gui/\(getuid())/com.example.player.agent"]])
        _ = await disk.putBack(result.moves, asAdministrator: false)
        #expect(notes.launchctl.last == ["bootstrap", "gui/\(getuid())", agent])
    }

    @Test func `nothing outside of the known folders can be moved, whoever asks`() async throws {
        defer { clean() }
        let library = home + "/Library"
        for folder in ["/Preferences/ByHost", "/Containers/com.example.player/Data", "/Application Support/Google/Chrome", "/Caches"] { try FileManager.default.createDirectory(atPath: library + folder, withIntermediateDirectories: true) }
        // Every container has links like this one, and they lead out of it.
        try write(home + "/Desktop/mine.txt")
        try FileManager.default.createSymbolicLink(atPath: library + "/Containers/com.example.player/Data/Desktop", withDestinationPath: home + "/Desktop")
        try FileManager.default.createSymbolicLink(atPath: library + "/Application Support/Linked", withDestinationPath: home + "/Desktop")
        try makeApp("Player", "com.example.player")
        let disk = disk()
        for path in [
            "", "/", "/System/Applications/Calculator.app", home, home + "/Documents", home + "/Documents/thesis.pages", library, library + "/Application Support", library + "/Caches",
            library + "/Preferences", library + "/Preferences/ByHost", library + "/Preferences/byhost", library + "/Preferences//ByHost", library + "/Application Support/",
            library + "/Application Support/../../Documents", library + "/Keychains/login.keychain-db", library + "/Application Support/MobileSync", library + "/Application Support/MobileSync/Backup",
            library + "/Application Support/Mobile\u{17F}ync", library + "/Application Support/mobilesync/Backup", library + "/Application Support/AddressBook", library + "/Application Support/AddressBook/Sources",
            library + "/Caches/com.apple.Safari", library + "/Containers/com.apple.mail", library + "/Containers/com.apple.mail/Data", library + "/Containers/com.example.player/Data",
            library + "/Containers/com.example.player/Data/Desktop/mine.txt", library + "/Application Support/Linked/mine.txt", library + "/Application Support/Google/Chrome/Default",
            library + "/Group Containers/group.com.apple.notes", library + "/Group Containers/group.is.workflow.shortcuts", library + "/Preferences/.GlobalPreferences.plist",
            shared + "/Preferences/SystemConfiguration", library + "/Mail/V10", library + "/Caches/com.example.player\0", apps, apps + "/readme.txt", apps + "/Player.app/Contents/PlugIns/Share.app",
            "relative/Library/Caches/a", root + "/Other/Fake.app", home + "/.ssh",
        ] { #expect(!disk.isAllowed(path), "\(path)") }
        for path in [
            apps + "/Player.app", apps + "/Utilities/Tool.app", library + "/Caches/com.example.player", library + "/Application Support/Google/Chrome", library + "/Containers/com.example.player",
            library + "/Preferences/ByHost/com.example.player.1.plist", shared + "/LaunchDaemons/com.example.plist", shared + "/LaunchDaemons/Player.plist", library + "/Application Support/Linked",
            library + "/Developer/Xcode/DerivedData", home + "/.npm/_cacache",
        ] { #expect(disk.isAllowed(path), "\(path)") }

        try write(home + "/Documents/thesis.pages")
        let result = await disk.moveToTrash([home + "/Documents/thesis.pages"])
        #expect(result.moves.isEmpty)
        #expect(result.problem != nil)
        #expect(FileManager.default.fileExists(atPath: home + "/Documents/thesis.pages"))
    }

    // MARK: Closing

    func player() async throws -> (disk: ProgramsOnDisk, app: InstalledApp) {
        try makeApp("Player", "com.example.player", extra: ["CFBundleExecutable": "player-with-a-long-name"])
        let disk = disk()
        return (disk, try #require(await disk.installedApps().first))
    }

    @Test func `an app counts as open wherever it runs from`() async throws {
        defer { clean() }
        let (disk, app) = try await player()
        let support = home + "/Library/Application Support/Player"
        func isOpen(_ path: String, _ owner: UInt32 = 501) -> Bool {
            notes.processes = [ProcessRow(pid: 99_999, owner: owner, path: path)]
            return disk.isOpen(app, taking: [app.path, support])
        }
        #expect(isOpen(app.path + "/Contents/MacOS/player"))
        // Discord starts from its folder with data.
        #expect(isOpen(support + "/app-1.2/Player.app/Contents/MacOS/Player"))
        // The bundle was replaced while the app was running: only the first letters of the name are left.
        #expect(isOpen("player-with-a-lo"))
        #expect(!isOpen("/Applications/Player 2.app/Contents/MacOS/player"))
        #expect(!isOpen("player"))
        // A service of the administrator is not a person.
        #expect(!isOpen(app.path + "/Contents/service", 0))
    }

    @Test func `an app open in the other account is not touched`() async throws {
        defer { clean() }
        let (disk, app) = try await player()
        notes.processes = [ProcessRow(pid: 99_999, owner: getuid() + 1, path: app.path + "/Contents/MacOS/player")]
        #expect(await disk.close(app, taking: [app.path])?.contains("в другой учётной записи") == true)
        // Nothing here could ever close a service of the administrator, so it is not a reason to refuse.
        notes.processes = [ProcessRow(pid: 99_999, owner: 0, path: app.path + "/Contents/service")]
        #expect(await disk.close(app, taking: [app.path]) == nil)
    }

    @Test func `a helper that runs from the folder with data is closed as well`() async throws {
        defer { clean() }
        let (_, app) = try await player()
        let helper = home + "/Library/Application Support/Player/helper"
        try FileManager.default.createDirectory(atPath: (helper as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/bin/sleep", toPath: helper)
        let process = Process()
        process.executableURL = URL(filePath: helper)
        process.arguments = ["60"]
        try process.run()
        // The real list of processes this time, the rest of the hands stays made up.
        let real = ProgramsOnDisk(home: home, shared: shared, appFolders: [apps], hands: .init(
            recycle: { _ in ([:], nil) }, putBackAsAdministrator: { _ in false }, launchctl: { _ in }, processes: { ProcessList.rows() }, copies: { _ in [] }, accounts: { 1 }
        ))
        let paths = [app.path, (helper as NSString).deletingLastPathComponent]
        #expect(real.isOpen(app, taking: paths))
        #expect(await real.close(app, taking: paths) == nil)
        #expect(!process.isRunning)
    }

    @Test func `only from the Trash and only to an allowed place does the administrator move anything`() throws {
        let script = AdministratorErrand.putBackScript([
            .init(from: "/Applications/It's me.app", to: "/Users/me/.Trash/It's me.app"), .init(from: "/etc/passwd", to: "/Users/me/.Trash/passwd"),
            .init(from: "/Applications/B.app", to: "/Users/me/Documents/B.app"), .init(from: "/Applications/C.app", to: "/Users/me/.Trash/../C.app"),
        ]) { $0.hasPrefix("/Applications/") }
        #expect(script == "/bin/mv -n '/Users/me/.Trash/It'\\''s me.app' '/Applications/It'\\''s me.app'")
        #expect(AdministratorErrand.putBackScript([.init(from: "/etc/passwd", to: "/Users/me/.Trash/passwd")]) { _ in false } == nil)
        let errand = AdministratorErrand.putBack([.init(from: "/a b", to: "/c")])
        #expect(AdministratorErrand(arguments: ["Ricasso"] + errand.arguments) == errand)
        #expect(AdministratorErrand(arguments: ["Ricasso", "--put-back", "/only-one"]) == nil)
    }

    // MARK: Leftovers and caches

    @Test func `orphans are grouped by app, and relatives of installed apps are left alone`() async throws {
        defer { clean() }
        try makeApp("Figma", "com.figma.Desktop")
        let library = home + "/Library/"
        for path in [
            "Caches/com.vanished-\(1).app/x", "Preferences/com.vanished-1.app.plist", "Preferences/com.vanished-1.app.helper-tool.plist", "Preferences/com.figma.agent.plist", "Preferences/com.apple.dock.plist",
            "Application Support/Something", "Preferences/com.github.nobody-knows.tool.plist",
        ] { try write(library + path) }
        let disk = disk()
        let found = await disk.leftovers(among: await disk.installedApps())
        #expect(Set(found.keys) == ["com.vanished-1.app", "com.github.nobody-knows.tool"])
        #expect(found["com.vanished-1.app"]?.count == 3)
    }

    @Test func `a folder something runs from is nobody's leftover`() async throws {
        defer { clean() }
        try write(home + "/Library/Application Support/com.vanished.agent/bin/agent")
        let disk = disk()
        #expect(await disk.leftovers(among: []).keys.sorted() == ["com.vanished.agent"])
        notes.processes = [ProcessRow(pid: 5, path: home + "/Library/Application Support/com.vanished.agent/bin/agent")]
        #expect(await disk.leftovers(among: []).isEmpty)
    }

    @Test func `one GitHub project does not cover for all the others`() {
        let app = InstalledApp(path: "/A.app", bundleID: "com.github.one.app", name: "One")
        #expect(ProgramsOnDisk.isKnown("com.github.one.app.helper", among: [app]))
        #expect(ProgramsOnDisk.isKnown("org.other.One", among: [app]))
        #expect(!ProgramsOnDisk.isKnown("com.github.two.app", among: [app]))
        #expect(ProgramsOnDisk.isKnown("com.google.Keystone", among: [InstalledApp(path: "/C.app", bundleID: "com.google.Chrome", name: "Chrome")]))
    }

    @Test func `a cache says whose it is and what it costs, and those that do not come back are not offered`() async throws {
        defer { clean() }
        try makeApp("Spotify", "com.spotify.client")
        for path in [
            "Library/Caches/com.spotify.client/a", "Library/Caches/com.apple.Safari/a", "Library/Caches/GeoServices/a", "Library/Caches/JetBrains/WebStorm2025.3/LocalHistory/a",
            "Library/Caches/pip/a", "Library/Caches/something/a", ".npm/_cacache/a", ".cache/huggingface/hub/a", ".cache/huggingface/token", "Library/Caches/file",
        ] { try write(home + "/" + path) }
        let spots = await disk().caches()
        #expect(spots.map(\.title).sorted() == ["Spotify", "something", "Модели Hugging Face", "Пакеты npm", "Пакеты pip"].sorted())
        #expect(spots.first { $0.title == "Spotify" }?.note == "Программа соберёт его заново")
        #expect(spots.first { $0.title == "something" }?.note == "Чья папка, Ricasso не знает")
        #expect(spots.first { $0.title.hasPrefix("Модели") }?.path.hasSuffix("/hub") == true)
    }

    // MARK: Sizes

    @Test func `a size is the space on the disk, links do not count for what they point at`() throws {
        defer { clean() }
        try write(root + "/big/a", bytes: 3_000_000)
        try write(root + "/folder/b", bytes: 1_000_000)
        try FileManager.default.createSymbolicLink(atPath: root + "/folder/link", withDestinationPath: root + "/big")
        let size = try #require(ProgramsOnDisk.measure(root + "/folder"))
        #expect((1_000_000..<1_200_000).contains(size))
        #expect(ProgramsOnDisk.measure(root + "/nothing") == nil)
    }

    @Test func `without full access the containers of other apps are not entered`() async throws {
        defer { clean() }
        let disk = disk()
        // There is no list of permissions on this made-up disk, so nothing is hidden.
        #expect(disk.seesEverything)
        for closed in [shared + "/Application Support/com.apple.TCC/TCC.db", home + "/Library/Safari"] {
            try write(closed)
            #expect(disk.seesEverything)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
            #expect(!disk.seesEverything)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: closed)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: home + "/Library/Safari")
        try write(home + "/Library/Containers/com.example.app/Data/a", bytes: 5000)
        try write(home + "/Library/Caches/com.example.app/a", bytes: 5000)
        #expect(await disk.size(of: home + "/Library/Containers/com.example.app") == nil)
        #expect(await disk.size(of: home + "/Library/Caches/com.example.app") != nil)
    }
}

@Suite struct JSONFileTests {
    @Test func `a record survives a restart, a broken one does not break the start`() throws {
        let folder = URL(filePath: NSTemporaryDirectory()).appending(path: "ricasso-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let place = folder.appending(path: "deep/list.json")
        let file = JSONFile<Int>(place)
        #expect(file.load().isEmpty)
        file.save([1, 2])
        #expect(file.load() == [1, 2])
        // One line from a version that wrote something else.
        try Data("[1, \"two\", 3]".utf8).write(to: place)
        #expect(file.load() == [1, 3])
        // Not a list at all: put aside, not written over.
        try Data("oops".utf8).write(to: place)
        #expect(file.load().isEmpty)
        file.save([4])
        #expect(try String(contentsOf: place.appendingPathExtension("broken"), encoding: .utf8) == "oops")
        #expect(file.load() == [4])
    }
}
