import AppKit
import CoreServices
import RicassoCore

/// Finds apps and their files, and moves them to the Trash.
///
/// Nothing here deletes. And nothing outside of `isAllowed` can even be moved, whatever the interface asks for.
public final class ProgramsOnDisk: ProgramsSystem {
    private let home: String
    private let libraries: [String]
    private let appFolders: [String]
    private let macOS: Hands

    /// Everything that changes something. The tests have hands of their own.
    struct Hands {
        var recycle: ([URL]) async -> (moved: [URL: URL], problem: String?)
        /// Moves back with the password of the administrator. `false` when it was not given.
        var putBackAsAdministrator: ([TrashResult.Move]) async -> Bool
        var launchctl: ([String]) async -> Void
        var processes: () -> [ProcessRow]
        /// Other copies of an app, wherever they are.
        var copies: @Sendable (String) -> [String]
        /// How many people use this Mac.
        var accounts: @Sendable () -> Int
        var ownID = Bundle.main.bundleIdentifier

        static let real = Hands(
            recycle: ProgramsOnDisk.recycleLikeFinder,
            putBackAsAdministrator: { await AdministratorErrand.putBack($0).send() == nil },
            launchctl: { _ = await Shell.run("/bin/launchctl", $0) },
            processes: { ProcessList.rows() },
            copies: { id in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).map { ProgramsOnDisk.plain($0) } },
            accounts: { ProgramsOnDisk.entries(of: "/Users").count { !$0.hasPrefix(".") && !["Shared", "Guest"].contains($0) && ProgramsOnDisk.isPlainFolder("/Users/" + $0) } }
        )
    }

    public convenience init() {
        self.init(home: NSHomeDirectory(), shared: "/Library", appFolders: ["/Applications", NSHomeDirectory() + "/Applications"], hands: .real)
    }

    /// The first of `appFolders` is the one that all accounts have in common.
    init(home: String, shared: String, appFolders: [String], hands: Hands) {
        self.home = home
        libraries = [home + "/Library", shared]
        self.appFolders = appFolders
        macOS = hands
    }

    /// The list of permissions and the folder of Safari open only with full access to the disk. Trying shows no dialog, and
    /// it puts the app on the list in System Settings, where only the switch is left to flip.
    public var seesEverything: Bool {
        [libraries[1] + "/Application Support/com.apple.TCC/TCC.db", libraries[0] + "/Safari"].allSatisfy { path in
            let file = Darwin.open(path, O_RDONLY)
            guard file >= 0 else { return errno == ENOENT }
            Darwin.close(file)
            return true
        }
    }

    // MARK: Apps

    public func installedApps() async -> [InstalledApp] {
        let folders = appFolders
        let (copies, ownID) = (macOS.copies, macOS.ownID)
        let isForSeveral = macOS.accounts() > 1
        return await Task.detached(priority: .userInitiated) {
            folders.flatMap { Self.bundles(in: $0, depth: 3) }.compactMap { path in
                guard var app = Self.app(at: path) else { return nil }
                app.refusal = Self.refusal(path: path, id: app.bundleID, ownID: ownID)
                app.isForEverybody = isForSeveral && path.hasPrefix(folders[0] + "/")
                // What is in the Trash or on a disk image that was never closed is not a copy anybody uses.
                app.copies = copies(app.bundleID).filter { $0 != path && !$0.contains("/.Trash") && !$0.hasPrefix("/Volumes/") && FileManager.default.fileExists(atPath: $0) }
                return app
            }
        }.value
    }

    nonisolated static func bundles(in folder: String, depth: Int) -> [String] {
        guard depth > 0, let entries = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        return entries.sorted().flatMap { entry -> [String] in
            let path = folder + "/" + entry
            if entry.hasSuffix(".app") { return [path] }
            // A link would lead out of the folder, and what is behind it would be counted twice.
            guard !entry.hasPrefix("."), isPlainFolder(path) else { return [] }
            return bundles(in: path, depth: depth - 1)
        }
    }

    nonisolated static func app(at path: String) -> InstalledApp? {
        // Apps for the iPhone sit one level deeper.
        let wrapped = (try? FileManager.default.contentsOfDirectory(atPath: path + "/Wrapper"))?.first { $0.hasSuffix(".app") }.map { path + "/Wrapper/" + $0 }
        guard let info = info(at: path) ?? wrapped.flatMap({ info(at: $0) }), let id = info["CFBundleIdentifier"] as? String else { return nil }
        return InstalledApp(
            path: path, bundleID: id, name: AppIdentity.name(of: URL(filePath: path)),
            otherNames: ["CFBundleDisplayName", "CFBundleName", "CFBundleExecutable"].compactMap { info[$0] as? String },
            partIDs: partIDs(of: path), groups: groups(of: path), version: info["CFBundleShortVersionString"] as? String, lastUsed: lastUsed(path)
        )
    }

    private nonisolated static func info(at path: String) -> [String: Any]? {
        for place in ["/Contents/Info.plist", "/Info.plist"] {
            guard let data = FileManager.default.contents(atPath: path + place) else { continue }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        }
        return nil
    }

    private nonisolated static func partIDs(of path: String) -> [String] {
        ["PlugIns", "Extensions", "XPCServices", "Library/LoginItems", "Library/SystemExtensions", "Frameworks", "Helpers"].flatMap { folder -> [String] in
            let folder = path + "/Contents/" + folder
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            // Frameworks are other people's code with other people's identifiers.
            return entries.filter { !$0.hasSuffix(".framework") && !$0.hasSuffix(".dylib") }.compactMap { info(at: folder + "/" + $0)?["CFBundleIdentifier"] as? String }
        }
    }

    private nonisolated static func groups(of path: String) -> [String] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &code) == errSecSuccess, let code else { return [] }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let entitlements = (information as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    private nonisolated static func lastUsed(_ path: String) -> Date? {
        MDItemCreate(kCFAllocatorDefault, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
    }

    nonisolated static func refusal(path: String, id: String?, ownID: String?) -> String? {
        var facts = stat()
        if lstat(path, &facts) == 0, facts.st_flags & UInt32(SF_RESTRICTED) != 0 { return L("Это часть macOS, убрать её нельзя.", "This is a part of macOS and cannot be removed.") }
        return id != nil && id == ownID ? L("Себя Ricasso отсюда не удаляет.", "Ricasso does not remove itself from here.") : nil
    }

    // MARK: Files of an app

    public func traces(of app: InstalledApp, among installed: [InstalledApp]) async -> [Trace] {
        let libraries = libraries
        return await Task.detached(priority: .userInitiated) {
            let rules = TraceRules(app: app, among: installed)
            let found = libraries.enumerated().flatMap { index, library in
                // Reports in the common folder belong to the administrator, and macOS clears them by itself. For their sake
                // alone nobody should be asked for a password.
                TracePlace.all.filter { index == 0 || $0.folder != "Logs/DiagnosticReports" }.flatMap { Self.traces(in: library, place: $0, rules: rules) }
            }
            return [Trace(path: app.path, kind: .app)] + Self.withoutNested(found).sorted { first, second in
                // What needs a decision goes last, so that it is not lost among the rest.
                (first.doubt == nil ? 0 : 1, first.kind.rawValue, first.path) < (second.doubt == nil ? 0 : 1, second.kind.rawValue, second.path)
            }
        }.value
    }

    private nonisolated static func traces(in library: String, place: TracePlace, rules: TraceRules) -> [Trace] {
        let folder = library + "/" + place.folder
        return entries(of: folder).flatMap { entry -> [Trace] in
            if let match = rules.match(entry, in: place) { return [Trace(path: folder + "/" + entry, kind: place.kind, doubt: match.doubt)] }
            guard place.knowsNames, place.kind != .launch, rules.isVendor(entry), isPlainFolder(folder + "/" + entry) else { return [] }
            return entries(of: folder + "/" + entry).compactMap { child in
                rules.match(child, insideVendor: entry, in: place).map { Trace(path: folder + "/" + entry + "/" + child, kind: place.kind, doubt: $0.doubt) }
            }
        }
    }

    private nonisolated static func withoutNested(_ traces: [Trace]) -> [Trace] {
        traces.filter { trace in !traces.contains { $0.path != trace.path && trace.path.hasPrefix($0.path + "/") } }
    }

    public func leftovers(among installed: [InstalledApp]) async -> [String: [Trace]] {
        let libraries = libraries
        // A folder something runs from has an owner, whether we know it or not.
        let running = macOS.processes().map(\.path)
        let found = await Task.detached(priority: .userInitiated) {
            var found: [String: [Trace]] = [:]
            for library in libraries {
                for place in TracePlace.all where place.folder != "Logs/DiagnosticReports" && place.folder != "Application Support/CrashReporter" {
                    for entry in Self.entries(of: library + "/" + place.folder) {
                        let path = library + "/" + place.folder + "/" + entry
                        guard let id = Leftovers.identifier(in: entry), !Self.isKnown(id, among: installed), !running.contains(where: { $0.hasPrefix(path + "/") }) else { continue }
                        found[id, default: []].append(Trace(path: path, kind: place.kind))
                    }
                }
            }
            return found
        }.value
        // An app can live anywhere. Launch Services knows about every one that was ever opened.
        return Self.grouped(found.filter { id, _ in !Self.isRegistered(id) })
    }

    /// `com.google.Keystone` stays as long as there is anything from Google: updaters and licenses are shared.
    nonisolated static func isKnown(_ id: String, among installed: [InstalledApp]) -> Bool {
        let id = id.lowercased()
        let family = family(of: id)
        // Some apps write their settings under an identifier that is not their own.
        let name = id.split(separator: ".").last.map(String.init) ?? id
        return installed.contains { app in
            app.name.lowercased() == name ||
            ([app.bundleID] + app.partIDs + app.groups.map { $0.replacing(/^group\./, with: "") }).contains { other in
                let other = other.lowercased()
                return other == id || id.hasPrefix(other + ".") || other.hasPrefix(id + ".") || family != nil && Self.family(of: other) == family
            }
        }
    }

    /// The first two words, unless they are a place where everybody keeps projects.
    private nonisolated static func family(of id: String) -> String? {
        let parts = id.split(separator: ".").prefix(2)
        guard parts.count == 2, !["github", "gitlab", "electron", "googlecode", "sourceforge"].contains(parts[1]) else { return nil }
        return parts.joined(separator: ".")
    }

    private static func isRegistered(_ id: String) -> Bool {
        // `com.foo.app.helper` belongs to `com.foo.app`.
        var parts = id.split(separator: ".")
        while parts.count > 2 {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: ".")) != nil { return true }
            parts.removeLast()
        }
        return id == Bundle.main.bundleIdentifier
    }

    /// `com.foo.app` and `com.foo.app.helper` are one app.
    nonisolated static func grouped(_ found: [String: [Trace]]) -> [String: [Trace]] {
        var groups: [String: [Trace]] = [:]
        for id in found.keys.sorted(by: { $0.count < $1.count }) {
            let head = groups.keys.first { id.lowercased().hasPrefix($0.lowercased() + ".") || id.lowercased() == $0.lowercased() } ?? id
            groups[head, default: []] += found[id] ?? []
        }
        return groups
    }

    // MARK: Caches

    public func caches() async -> [CacheSpot] {
        let home = home
        let installed = await installedApps()
        return await Task.detached(priority: .userInitiated) {
            let known = Self.workshopCaches.map { CacheSpot(path: home + "/" + $0.path, title: $0.title, note: $0.note) }
            let folder = home + "/Library/Caches"
            let marks = installed.map { ($0.name, Set(([$0.bundleID, $0.name] + $0.otherNames).map(TraceRules.folded))) }
            let others = Self.entries(of: folder).filter { entry in
                // The editors of JetBrains keep the history of every edit here. That does not come back.
                !TraceRules.isOfMacOS(entry) && TraceRules.folded(entry) != "jetbrains" && !known.contains { $0.path == folder + "/" + entry }
            }.map { entry in
                let name = TraceRules.folded(Leftovers.withoutKnownEndings(entry))
                let owner = marks.first { $0.1.contains(name) }?.0
                return CacheSpot(path: folder + "/" + entry, title: owner ?? entry, note: owner == nil ? L("Чья папка, Ricasso не знает", "Ricasso does not know whose folder this is") : L("Программа соберёт его заново", "The app will build it again"))
            }
            return (known + others).filter { Self.isPlainFolder($0.path) }
        }.value
    }

    /// Outside of the common folder for caches.
    private nonisolated static var workshopCaches: [(path: String, title: String, note: String)] { [
        ("Library/Developer/Xcode/DerivedData", L("Сборки Xcode", "Xcode builds"), L("Следующая сборка будет долгой", "The next build will take long")),
        ("Library/Developer/CoreSimulator/Caches", L("Кэш симулятора iPhone", "iPhone simulator cache"), L("Симулятор соберёт его заново", "The simulator will build it again")),
        (".npm/_cacache", L("Пакеты npm", "npm packages"), L("Скачаются снова", "Will be downloaded again")),
        ("Library/pnpm/store", L("Пакеты pnpm", "pnpm packages"), L("Скачаются снова", "Will be downloaded again")),
        (".bun/install/cache", L("Пакеты bun", "bun packages"), L("Скачаются снова", "Will be downloaded again")),
        (".yarn/berry/cache", L("Пакеты yarn", "yarn packages"), L("Скачаются снова", "Will be downloaded again")),
        (".cargo/registry", L("Пакеты Rust", "Rust packages"), L("Скачаются снова", "Will be downloaded again")),
        (".gradle/caches", L("Пакеты Gradle", "Gradle packages"), L("Скачаются снова", "Will be downloaded again")),
        ("go/pkg/mod", L("Пакеты Go", "Go packages"), L("Скачаются снова", "Will be downloaded again")),
        (".cache/uv", L("Пакеты uv", "uv packages"), L("Скачаются снова", "Will be downloaded again")),
        (".cache/pip", L("Пакеты pip", "pip packages"), L("Скачаются снова", "Will be downloaded again")),
        (".cache/huggingface/hub", L("Модели Hugging Face", "Hugging Face models"), L("Скачаются снова, это могут быть десятки гигабайт", "Will be downloaded again, and that may be tens of gigabytes")),
        ("Library/Caches/Homebrew", L("Скачанное Homebrew", "Homebrew downloads"), L("Скачается снова", "Will be downloaded again")),
        ("Library/Caches/pip", L("Пакеты pip", "pip packages"), L("Скачаются снова", "Will be downloaded again")),
        ("Library/Caches/pnpm", L("Кэш pnpm", "pnpm cache"), L("Соберётся заново", "Will be built again")),
        ("Library/Caches/go-build", L("Сборки Go", "Go builds"), L("Следующая сборка будет долгой", "The next build will take long")),
        ("Library/Caches/ms-playwright", L("Браузеры Playwright", "Playwright browsers"), L("Вернёт только команда npx playwright install", "Only npx playwright install brings them back")),
    ] }

    // MARK: Sizes

    public func size(of path: String) async -> Int64? {
        // Without full access macOS would ask the person about every single app.
        if !seesEverything, path.contains("/Containers/") || path.contains("/Group Containers/") { return nil }
        let measuring = Task.detached(priority: .utility) { Self.measure(path) }
        return await withTaskCancellationHandler { await measuring.value } onCancel: { measuring.cancel() }
    }

    /// Space on the disk, not the length of the files. Does not follow links and does not leave the disk.
    nonisolated static func measure(_ path: String) -> Int64? {
        guard let root = strdup(path) else { return nil }
        defer { free(root) }
        var roots: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return nil }
        defer { fts_close(tree) }
        var total: Int64 = 0
        var count = 0
        while let entry = fts_read(tree) {
            count += 1
            if count % 2000 == 0, Task.isCancelled { return nil }
            switch Int32(entry.pointee.fts_info) {
            // A folder comes twice, on the way in and on the way out.
            case FTS_DP: continue
            case FTS_ERR, FTS_NS, FTS_DNR: if entry.pointee.fts_level == 0 { return nil }
            default: total += Int64(entry.pointee.fts_statp.pointee.st_blocks) * 512
            }
        }
        return total
    }

    // MARK: Closing

    /// Processes that would lose the ground under their feet: everything that runs from the app or from one of the other
    /// paths. Discord, for example, starts from its folder in Application Support, and Figma keeps an agent there.
    private func processes(of app: InstalledApp, taking paths: [String]) -> [ProcessRow] {
        // The kernel names files without links on the way.
        let folders = Set((paths + [app.path]).flatMap { [$0, Self.real($0) ?? $0] }).map { $0 + "/" }
        // When its bundle was replaced or removed, a process has no path any more, only the first letters of its name.
        let names = Set(app.otherNames.map { String($0.prefix(16)) })
        return macOS.processes().filter { row in
            folders.contains(where: row.path.hasPrefix) || !row.path.contains("/") && names.contains(row.path)
        }
    }

    /// The apps macOS knows by this identifier, in this account.
    private func openApps(_ app: InstalledApp) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).filter { !$0.isTerminated }
    }

    /// Services of the administrator do not count: nobody can close them, and they go on until the next restart anyway.
    private static func isPerson(_ owner: UInt32) -> Bool { owner >= 501 }

    public func isOpen(_ app: InstalledApp, taking paths: [String]) -> Bool {
        !openApps(app).isEmpty || processes(of: app, taking: paths).contains { Self.isPerson($0.owner) }
    }

    public func close(_ app: InstalledApp, taking paths: [String]) async -> String? {
        let me = getuid()
        guard !processes(of: app, taking: paths).contains(where: { Self.isPerson($0.owner) && $0.owner != me }) else {
            return L("\(app.name) открыта в другой учётной записи этого Mac. Сначала закрой её там.", "\(app.name) is open in another account of this Mac. Close it there first.")
        }
        let own = processes(of: app, taking: paths).map(\.pid)
        let known = openApps(app) + NSWorkspace.shared.runningApplications.filter { own.contains($0.processIdentifier) }
        known.forEach { $0.terminate() }
        for step in 0..<40 {
            let left = processes(of: app, taking: paths).filter { $0.owner == me }
            let isAsking = known.contains { !$0.isTerminated }
            if left.isEmpty, !isAsking { return nil }
            // Whatever has a window or a menu may be asking whether to save. Only when all of them are gone, helpers are told
            // to follow: they have nothing to ask.
            if step > 4, !isAsking { left.forEach { kill($0.pid, SIGTERM) } }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return L("\(app.name) не закрывается. Закрой программу сам и попробуй ещё раз.", "\(app.name) does not close. Close it yourself and try again.")
    }

    // MARK: Trash

    /// An app in one of the folders for apps, or an entry of one of the folders where apps leave files, at most one level
    /// deeper: `Google/Chrome`. Never such a folder itself, never anything of macOS, never a way out through a link or `..`.
    func isAllowed(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard path.hasPrefix("/"), !path.contains("\0"), !parts.contains(where: { ["", ".", ".."].contains($0) }) else { return false }
        if TraceRules.folded(path).hasSuffix(".app") {
            return appFolders.contains { inside($0, path) != nil } && parts.count { TraceRules.folded(String($0)).hasSuffix(".app") } == 1
        }
        if Self.workshopCaches.contains(where: { path == home + "/" + $0.path }) { return leadsStraight(path, from: home) }
        // The deepest folder counts: `Preferences/ByHost` is a place of its own.
        let places = libraries.flatMap { library in TracePlace.all.map { (folder: library + "/" + $0.folder, knowsNames: $0.knowsNames) } }
        guard let place = places.filter({ inside($0.folder, path) != nil }).max(by: { $0.folder.count < $1.folder.count }), let below = inside(place.folder, path),
              below.count <= (place.knowsNames ? 2 : 1), !below.contains(where: TraceRules.isOfMacOS) else { return false }
        // `SystemConfiguration` among identifiers is nobody's settings.
        return place.knowsNames || below[0].contains(".")
    }

    /// The names on the way from the folder down to the path. `nil` when it is not below, or when a link is on the way.
    private func inside(_ folder: String, _ path: String) -> [String]? {
        guard path.hasPrefix(folder + "/"), leadsStraight(path, from: folder) else { return nil }
        return path.dropFirst(folder.count + 1).split(separator: "/").map(String.init)
    }

    private func leadsStraight(_ path: String, from folder: String) -> Bool {
        // A folder that does not exist leads nowhere, and there is nothing to move.
        guard let start = Self.real(folder), let end = Self.real((path as NSString).deletingLastPathComponent) else { return true }
        return TraceRules.folded(end) == TraceRules.folded(start + (path as NSString).deletingLastPathComponent.dropFirst(folder.count))
    }

    public func moveToTrash(_ paths: [String]) async -> TrashResult {
        let allowed = paths.filter { path in
            let id = path.hasSuffix(".app") ? Self.info(at: path)?["CFBundleIdentifier"] as? String : Leftovers.identifier(in: Programs.name(of: path))
            return isAllowed(path) && Self.refusal(path: path, id: id, ownID: macOS.ownID) == nil
        }
        if allowed.count < paths.count { Journal.trouble("refused to trash \(paths.count - allowed.count) of \(paths.count) paths") }
        guard !allowed.isEmpty else { return TrashResult(problem: L("Это Ricasso не трогает.", "Ricasso does not touch this.")) }

        // The app goes first and alone. If the password dialog is dismissed, it must not stay behind without its files.
        let apps = allowed.filter { $0.hasSuffix(".app") }
        let rest = allowed.filter { !$0.hasSuffix(".app") }
        // Background tasks go on until the next login, although their files are gone.
        let tasks = rest.filter { $0.hasPrefix(libraries[0] + "/LaunchAgents/") }.reduce(into: [String: String]()) { labels, path in
            labels[path] = (FileManager.default.contents(atPath: path).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any])?["Label"] as? String
        }
        var result = TrashResult()
        if !apps.isEmpty { await move(apps, into: &result) }
        if apps.allSatisfy({ app in result.moves.contains { $0.from == app } }) {
            if !rest.isEmpty { await move(rest, into: &result) }
        } else if !rest.isEmpty {
            result.problem = [result.problem, L("Программа осталась на месте, поэтому её файлы не тронуты.", "The app has stayed where it was, so its files were not touched.")].compactMap(\.self).joined(separator: " ")
        }
        for move in result.moves { if let label = tasks[move.from] { await macOS.launchctl(["bootout", "gui/\(getuid())/\(label)"]) } }
        if allowed.count < paths.count { result.problem = [result.problem, L("Часть файлов Ricasso не трогает.", "Some of the files Ricasso does not touch.")].compactMap(\.self).joined(separator: " ") }
        Journal.note("moved \(result.moves.count) of \(paths.count) items to the Trash")
        return result
    }

    private func move(_ paths: [String], into result: inout TrashResult) async {
        let (moved, problem) = await macOS.recycle(paths.map { URL(filePath: $0) })
        result.moves += moved.map { TrashResult.Move(from: Self.plain($0.key), to: Self.plain($0.value)) }.sorted { $0.from < $1.from }
        if let problem { result.problem = [result.problem, problem].compactMap(\.self).joined(separator: " ") }
    }

    public func putBack(_ moves: [TrashResult.Move], asAdministrator: Bool) async -> [TrashResult.Failure] {
        let files = FileManager.default
        var failures: [TrashResult.Failure] = []
        var stuck: [TrashResult.Move] = []
        for move in moves {
            var facts = stat()
            if lstat(move.to, &facts) != 0, errno == ENOENT {
                failures.append(.init(move: move, reason: .gone))
            } else if lstat(move.from, &facts) == 0 {
                failures.append(.init(move: move, reason: .occupied))
            } else {
                stuck.append(move)
            }
        }
        for move in stuck where !files.fileExists(atPath: (move.from as NSString).deletingLastPathComponent) {
            try? files.createDirectory(atPath: (move.from as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        }
        if asAdministrator { if !stuck.isEmpty { _ = await macOS.putBackAsAdministrator(stuck) } } else {
            for move in stuck { try? files.moveItem(atPath: move.to, toPath: move.from) }
        }
        for move in stuck {
            var facts = stat()
            guard lstat(move.from, &facts) == 0 else {
                failures.append(.init(move: move, reason: .denied))
                continue
            }
            if move.from.hasPrefix(libraries[0] + "/LaunchAgents/") { await macOS.launchctl(["bootstrap", "gui/\(getuid())", move.from]) }
        }
        return failures
    }

    /// The same way Finder does it: asks for a password when the file belongs to the administrator.
    private static func recycleLikeFinder(_ urls: [URL]) async -> (moved: [URL: URL], problem: String?) {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.recycle(urls) { moved, error in
                let isCancelled = (error as? CocoaError)?.code == .userCancelled
                continuation.resume(returning: (moved, isCancelled ? nil : error.map { L("macOS говорит: \($0.localizedDescription)", "macOS says: \($0.localizedDescription)") }))
            }
        }
    }

    // MARK: Folders

    private nonisolated static func entries(of folder: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] }

    /// Not a link to somewhere else.
    private nonisolated static func isPlainFolder(_ path: String) -> Bool {
        var facts = stat()
        return lstat(path, &facts) == 0 && facts.st_mode & S_IFMT == S_IFDIR
    }

    /// `nil` when there is nothing there.
    private nonisolated static func real(_ path: String) -> String? {
        guard let found = realpath(path, nil) else { return nil }
        defer { free(found) }
        return String(cString: found)
    }

    private nonisolated static func plain(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}
