import Foundation
import RicassoCore

/// A disk with a few apps on it. Things that go to the Trash really disappear from it, and come back when they are put back.
public final class StandInPrograms: ProgramsSystem {
    public var seesEverything = true
    public var apps: [InstalledApp]
    public var traces: [String: [Trace]]
    public var orphans: [String: [Trace]]
    public var spots: [CacheSpot]
    public var sizes: [String: Int64]
    /// Runs while the size of a path is being found.
    public var duringMeasuring: (String) async -> Void = { _ in }
    /// Paths of apps that are open.
    public var running: Set<String> = []
    /// Why an app does not close when it is asked to.
    public var stubborn: String?
    /// Paths that macOS does not let go.
    public var locked: Set<String> = []
    /// Paths that belong to the administrator: they come back only with the password.
    public var foreign: Set<String> = []
    /// Paths that are not in the Trash any more.
    public var emptied: Set<String> = []
    public var isPasswordGiven = true
    /// How long an app takes to close.
    public var closing: Duration?
    public private(set) var trashed: [String] = []
    public private(set) var closed: [String] = []
    /// The apps the last search was told about.
    public private(set) var lastNeighbours: [String] = []
    /// Lets a test look at the state in the middle of a search.
    public var delay: Duration?

    private static let library = "/Users/demo/Library/"
    private static let day: TimeInterval = 86_400

    public init() {
        func app(_ name: String, _ id: String, version: String, days: Double?, refusal: String? = nil) -> InstalledApp {
            InstalledApp(path: "/Applications/\(name).app", bundleID: id, name: name, version: version, lastUsed: days.map { .now - $0 * Self.day }, refusal: refusal)
        }
        apps = [
            app("Google Chrome", "com.google.Chrome", version: "143.0.7499.110", days: 0.02), app("Figma", "com.figma.Desktop", version: "126.1.2", days: 0.3),
            app("Telegram", "ru.keepcoder.Telegram", version: "12.4", days: 0.1), app("Spotify", "com.spotify.client", version: "1.2.78", days: 2),
            app("Xcode", "com.apple.dt.Xcode", version: "27.3", days: 9), app("zoom.us", "us.zoom.xos", version: "6.6.11", days: 47),
            app("Sketch", "com.bohemiancoding.sketch3", version: "101.7", days: 240), app("Safari", "com.apple.Safari", version: "27.2", days: 14, refusal: L("Это часть macOS, убрать её нельзя.", "This is a part of macOS and cannot be removed.")),
        ]
        let library = Self.library
        traces = [
            "/Applications/Sketch.app": [
                Trace(path: "/Applications/Sketch.app", kind: .app),
                Trace(path: library + "Application Support/com.bohemiancoding.sketch3", kind: .data),
                Trace(path: library + "Application Support/Sketch Mirror", kind: .data, doubt: .resemblance),
                Trace(path: library + "Group Containers/WUGMZZ5K46.com.bohemiancoding.sketch3", kind: .container),
                Trace(path: library + "Preferences/com.bohemiancoding.sketch3.plist", kind: .settings),
                Trace(path: library + "Caches/com.bohemiancoding.sketch3", kind: .cache),
                Trace(path: library + "Logs/Sketch", kind: .logs),
            ],
            "/Applications/Figma.app": [
                Trace(path: "/Applications/Figma.app", kind: .app), Trace(path: library + "Application Support/Figma", kind: .data),
                Trace(path: library + "Preferences/com.figma.Desktop.plist", kind: .settings),
            ],
            "/Applications/Safari.app": [Trace(path: "/Applications/Safari.app", kind: .app)],
        ]
        orphans = [
            "com.colliderli.iina": [Trace(path: library + "Application Support/com.colliderli.iina", kind: .data), Trace(path: library + "Preferences/com.colliderli.iina.plist", kind: .settings)],
            "com.example.radio": [Trace(path: library + "Preferences/com.example.radio.plist", kind: .settings)],
            "org.videolan.vlc": [Trace(path: library + "Caches/org.videolan.vlc", kind: .cache)],
        ]
        spots = [
            CacheSpot(path: library + "Developer/Xcode/DerivedData", title: L("Сборки Xcode", "Xcode builds"), note: L("Следующая сборка будет долгой", "The next build will take long")),
            CacheSpot(path: "/Users/demo/.npm/_cacache", title: L("Пакеты npm", "npm packages"), note: L("Скачаются снова", "Will be downloaded again")),
            CacheSpot(path: library + "Caches/com.spotify.client", title: "Spotify", note: L("Программа соберёт его заново", "The app will build it again")),
            CacheSpot(path: library + "Caches/com.google.Chrome", title: "Google Chrome", note: L("Программа соберёт его заново", "The app will build it again")),
            CacheSpot(path: library + "Caches/tiny", title: "tiny", note: L("Программа соберёт его заново", "The app will build it again")),
        ]
        sizes = [
            "/Applications/Google Chrome.app": 1_240_000_000, "/Applications/Figma.app": 512_000_000, "/Applications/Telegram.app": 218_000_000,
            "/Applications/Spotify.app": 356_000_000, "/Applications/Xcode.app": 5_480_000_000, "/Applications/zoom.us.app": 214_000_000,
            "/Applications/Sketch.app": 184_000_000, "/Applications/Safari.app": 16_000_000,
            library + "Application Support/com.bohemiancoding.sketch3": 1_210_000_000, library + "Application Support/Sketch Mirror": 3_100_000,
            library + "Group Containers/WUGMZZ5K46.com.bohemiancoding.sketch3": 48_000, library + "Preferences/com.bohemiancoding.sketch3.plist": 12_000,
            library + "Caches/com.bohemiancoding.sketch3": 420_000_000, library + "Logs/Sketch": 1_900_000, library + "Application Support/Figma": 890_000_000,
            library + "Preferences/com.figma.Desktop.plist": 4_096, library + "Application Support/com.colliderli.iina": 46_000_000,
            library + "Preferences/com.colliderli.iina.plist": 8_192, library + "Preferences/com.example.radio.plist": 4_096,
            library + "Caches/org.videolan.vlc": 131_000_000, library + "Developer/Xcode/DerivedData": 18_700_000_000, "/Users/demo/.npm/_cacache": 3_900_000_000,
            library + "Caches/com.spotify.client": 2_400_000_000, library + "Caches/com.google.Chrome": 1_100_000_000, library + "Caches/tiny": 2_000,
        ]
    }

    private func wait() async { if let delay { try? await Task.sleep(for: delay) } }
    private func isThere(_ path: String) -> Bool { !trashed.contains { path == $0 || path.hasPrefix($0 + "/") } }

    public func installedApps() async -> [InstalledApp] {
        await wait()
        return apps.filter { isThere($0.path) }
    }

    public func traces(of app: InstalledApp, among installed: [InstalledApp]) async -> [Trace] {
        lastNeighbours = installed.map(\.name)
        await wait()
        return (traces[app.path] ?? [Trace(path: app.path, kind: .app)]).filter { isThere($0.path) }
    }

    public func leftovers(among installed: [InstalledApp]) async -> [String: [Trace]] {
        await wait()
        return orphans.mapValues { $0.filter { isThere($0.path) } }.filter { !$0.value.isEmpty }
    }

    public func caches() async -> [CacheSpot] {
        await wait()
        return spots.filter { isThere($0.path) }
    }

    public func size(of path: String) async -> Int64? {
        await duringMeasuring(path)
        return Task.isCancelled ? nil : sizes[path]
    }
    public func isOpen(_ app: InstalledApp, taking paths: [String]) -> Bool { running.contains(app.path) }

    public func close(_ app: InstalledApp, taking paths: [String]) async -> String? {
        if let closing { try? await Task.sleep(for: closing) }
        if let stubborn { return stubborn }
        closed.append(app.path)
        running.remove(app.path)
        return nil
    }

    public func moveToTrash(_ paths: [String]) async -> TrashResult {
        await wait()
        let free = paths.filter { !locked.contains($0) }
        trashed += free
        return TrashResult(moves: free.map { .init(from: $0, to: "/Users/demo/.Trash/" + ($0 as NSString).lastPathComponent) }, problem: free.count < paths.count ? L("Нет прав на один из файлов.", "No rights for one of the files.") : nil)
    }

    public func putBack(_ moves: [TrashResult.Move], asAdministrator: Bool) async -> [TrashResult.Failure] {
        let failures = moves.compactMap { move -> TrashResult.Failure? in
            if emptied.contains(move.from) { return .init(move: move, reason: .gone) }
            return foreign.contains(move.from) && !(asAdministrator && isPasswordGiven) ? .init(move: move, reason: .denied) : nil
        }
        trashed.removeAll { path in moves.contains { $0.from == path } && !failures.contains { $0.move.from == path } }
        return failures
    }
}

extension StandInScene {
    /// A process list for two people and a system.
    public static let processes: [ProcessRow] = {
        func row(_ pid: Int32, _ path: String, _ seconds: Double, _ megabytes: Int64, owner: UInt32 = 501, responsible: Int32? = nil) -> ProcessRow {
            ProcessRow(pid: pid, responsible: responsible, owner: owner, path: path, processorTime: seconds, memory: megabytes * 1_048_576)
        }
        let chrome = "/Applications/Google Chrome.app/Contents/"
        return [
            row(400, chrome + "MacOS/Google Chrome", 90, 640), row(401, chrome + "Frameworks/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Helper", 210, 2900),
            row(402, chrome + "Frameworks/Helpers/Google Chrome Helper (GPU).app/Contents/MacOS/Helper", 160, 710),
            row(410, "/Applications/Figma.app/Contents/MacOS/Figma", 120, 1850), row(420, "/Applications/Telegram.app/Contents/MacOS/Telegram", 8, 420),
            row(430, "/Applications/Xcode.app/Contents/MacOS/Xcode", 260, 3400), row(440, "/opt/homebrew/bin/node", 44, 980),
            row(450, chrome + "MacOS/Google Chrome", 60, 1240, owner: 502), row(460, "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", 300, 810, owner: 88),
            row(470, "/System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Support/mds_stores", 34, 260, owner: 0),
        ]
    }()
}
