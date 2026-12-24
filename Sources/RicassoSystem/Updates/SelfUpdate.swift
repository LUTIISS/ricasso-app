import Foundation
import RicassoCore
import Security

/// Brings a new version from the releases on GitHub and puts it in the place of the running app.
///
/// What arrives this way is not marked as downloaded, so macOS does not stop it the way it stops the first download, and the
/// permissions stay, because the signature is the same.
public final class SelfUpdate: UpdateSystem {
    /// It has not worked now. Later it may.
    nonisolated enum Trouble: LocalizedError {
        case noAnswer, notFetched, notInstalled

        var errorDescription: String? {
            switch self {
            case .noAnswer: L("GitHub не ответил. Проверь, есть ли интернет.", "GitHub did not answer. Check the connection.")
            case .notFetched: L("Новая версия не скачалась.", "The new version could not be fetched.")
            case .notInstalled: L("Поставить новую версию не вышло. Она лежит на ricasso.dev.", "The new version could not be installed. It is on ricasso.dev.")
            }
        }
    }

    /// The version is here, and it must not be put in place.
    nonisolated enum Unfit: LocalizedError, Refusal {
        case strange, notOurs, wrongVersion, needsNewerSystem(Version)

        var errorDescription: String? {
            switch self {
            case .strange: L("В архиве новой версии не то, что должно быть.", "The archive of the new version does not hold what it should.")
            case .notOurs: L("Новую версию подписал не Ricasso. Она не установлена.", "The new version is not signed by Ricasso. It was not installed.")
            case .wrongVersion: L("В архиве новой версии лежит другая.", "The archive of the new version holds another one.")
            case .needsNewerSystem(let system): L("Вышла новая версия, но ей нужна macOS \(system).", "There is a new version, but it needs macOS \(system).")
            }
        }
    }

    public let current: Version
    private let app: URL
    private let shelf: URL
    private let rule: SecRequirement?
    private let web: any Web
    private let unpacker: [String]
    /// How long the unpacker may take, in seconds. An archive of three megabytes needs a fraction of one.
    private let patience: TimeInterval

    public static let releases = URL(string: "https://github.com/LUTIISS/ricasso-app/releases")!

    public convenience init?() {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let version = (info["CFBundleShortVersionString"] as? String).flatMap(Version.init) else { return nil }
        self.init(
            current: version, app: Bundle.main.bundleURL, shelf: .applicationSupportDirectory.appending(path: "Ricasso/Update", directoryHint: .isDirectory),
            rule: Signature.ownRule, web: GitHubWeb()
        )
    }

    init(
        current: Version, app: URL, shelf: URL, rule: SecRequirement?, web: any Web, unpacker: [String] = ["/usr/bin/ditto", "-x", "-k"], patience: TimeInterval = 60
    ) {
        self.current = current
        self.app = app
        self.shelf = shelf
        self.rule = rule
        self.web = web
        self.unpacker = unpacker
        self.patience = patience
        // What lies there from before the last update, or from one that was cut short, is of no use any more.
        if waiting == nil { try? FileManager.default.removeItem(at: shelf) }
    }

    /// Fetched and looked at, ready to be put in place.
    private var shelved: URL { shelf.appending(path: "Ricasso.app", directoryHint: .isDirectory) }

    public var canReplaceItself: Bool {
        let files = FileManager.default
        let folder = app.deletingLastPathComponent().path
        // An app opened right from the downloads runs from a copy macOS has made of it, and that copy is thrown away.
        guard rule != nil, app.pathExtension == "app", !app.path.contains("/AppTranslocation/") else { return false }
        let owner = (try? files.attributesOfItem(atPath: app.path)[.ownerAccountID] as? NSNumber)?.uint32Value
        return owner == getuid() && files.isWritableFile(atPath: folder) && files.isWritableFile(atPath: app.path)
    }

    public var waiting: Version? {
        guard let version = Self.version(ofAppAt: shelved), version > current else { return nil }
        return version
    }

    // MARK: Fetching

    /// The page of the latest release sends everybody on to the page of its version. That address is all that is needed, and
    /// it has no limit on how often it may be asked for, unlike the interface for programs.
    ///
    /// Whose page it is does not matter: a repository that gets another name sends everybody on as well, and the copies out
    /// there know only the old one. The signature tells who has made the archive.
    public func newest() async throws -> Version {
        guard let page = try? await web.end(of: Self.releases.appending(path: "latest")),
              page.deletingLastPathComponent().path.hasSuffix("/releases/tag"), let version = Version(page.lastPathComponent) else { throw Trouble.noAnswer }
        return version
    }

    public func fetch(_ version: Version) async throws {
        let files = FileManager.default
        try files.createDirectory(at: shelf, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let desk = shelf.appending(path: "Unpacked-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: desk, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: desk) }

        let archive = desk.appending(path: "Ricasso.zip")
        do { try await web.download(Self.releases.appending(path: "download/v\(version)/Ricasso.zip"), to: archive) } catch { throw Trouble.notFetched }
        let content = desk.appending(path: "content", directoryHint: .isDirectory)
        let unpacked = await Shell.run(unpacker[0], unpacker.dropFirst() + [archive.path, content.path], limit: patience)
        // Not a word from the unpacker: the Mac is standing still. That says nothing about the archive, and later it may work.
        guard unpacked.status >= 0 else { throw Trouble.notFetched }
        guard unpacked.status == 0 else { throw Unfit.strange }
        let fresh = content.appending(path: "Ricasso.app", directoryHint: .isDirectory)
        guard (try? files.contentsOfDirectory(atPath: content.path)) == ["Ricasso.app"] else { throw Unfit.strange }
        try examine(fresh, expecting: version)

        try? files.removeItem(at: shelved)
        try files.moveItem(at: fresh, to: shelved)
        Journal.note("update: \(version) is here")
    }

    /// The signature first: nothing else in there can be believed before.
    private func examine(_ candidate: URL, expecting version: Version) throws {
        guard let rule, Signature.holds(rule, forAppAt: candidate) else { throw Unfit.notOurs }
        // An old version is signed just as well. Nobody may be led back to one with a known hole.
        guard Self.version(ofAppAt: candidate) == version, version > current else { throw Unfit.wrongVersion }
        guard let needed = Self.info(ofAppAt: candidate)["LSMinimumSystemVersion"] as? String, let system = Version(needed) else { throw Unfit.strange }
        let this = ProcessInfo.processInfo.operatingSystemVersion
        guard let here = Version("\(this.majorVersion).\(this.minorVersion).\(this.patchVersion)"), system <= here else { throw Unfit.needsNewerSystem(system) }
    }

    private static func info(ofAppAt url: URL) -> [String: Any] {
        NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist")) as? [String: Any] ?? [:]
    }

    private static func version(ofAppAt url: URL) -> Version? {
        (info(ofAppAt: url)["CFBundleShortVersionString"] as? String).flatMap(Version.init)
    }

    // MARK: Putting it in place

    public func install() throws {
        guard let version = waiting, canReplaceItself else { throw Trouble.notInstalled }
        let files = FileManager.default
        // On the disk of the app, so that the exchange itself is a single step.
        let desk = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: desk) }
        let fresh = desk.appending(path: "Ricasso.app", directoryHint: .isDirectory)
        try files.copyItem(at: shelved, to: fresh)
        // Once more, and exactly what is going to be put in place: it has been lying around since it was fetched.
        do {
            try examine(fresh, expecting: version)
        } catch {
            try? files.removeItem(at: shelved)
            throw error
        }
        // Nothing of the old app is carried over, least of all the mark of a download: with it macOS would stop the new one.
        _ = try files.replaceItemAt(app, withItemAt: fresh, options: .usingNewMetadataOnly)
        try? files.removeItem(at: shelved)
        Journal.note("update: \(version) is in place of \(current)")
    }
}

/// What the update asks the network for. The tests answer from a folder.
protocol Web: AnyObject {
    /// Where an address leads in the end.
    func end(of address: URL) async throws -> URL?
    func download(_ address: URL, to file: URL) async throws
}

/// The one place in Ricasso that goes to the network. It keeps nothing between two questions and tells GitHub nothing but its
/// name: not the version, not the Mac.
final class GitHubWeb: Web {
    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        settings.timeoutIntervalForResource = 600
        settings.httpAdditionalHeaders = ["User-Agent": "Ricasso", "Accept-Language": "en"]
        settings.httpShouldSetCookies = false
        settings.httpCookieAcceptPolicy = .never
        return URLSession(configuration: settings)
    }()

    func end(of address: URL) async throws -> URL? {
        var question = URLRequest(url: address)
        question.httpMethod = "HEAD"
        return try await session.data(for: question).1.url
    }

    func download(_ address: URL, to file: URL) async throws {
        let (fresh, answer) = try await session.download(from: address)
        defer { try? FileManager.default.removeItem(at: fresh) }
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try FileManager.default.moveItem(at: fresh, to: file)
    }
}
