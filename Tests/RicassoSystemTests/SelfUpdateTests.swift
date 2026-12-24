import Foundation
import RicassoCore
@testable import RicassoSystem
import Security
import Testing

/// Small apps with real signatures. The certificates are made for the test and live in a keychain of their own.
private enum Workshop {
    struct Seal {
        let home: URL
        let keychain: String
        let fingerprint: String
    }

    static let ours = seal()
    static let strangers = seal()
    static let identifier = "com.example.knife"

    @discardableResult
    static func run(_ path: String, _ arguments: [String], home: URL? = nil) -> String {
        let process = Process()
        let (output, trouble) = (Pipe(), folder().appending(path: "trouble"))
        FileManager.default.createFile(atPath: trouble.path, contents: nil)
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        if let home { process.environment = ProcessInfo.processInfo.environment.merging(["HOME": home.path]) { $1 } }
        process.standardOutput = output
        process.standardError = try? FileHandle(forWritingTo: trouble)
        try? process.run()
        let answer = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            Issue.record("\(path) \(arguments.first ?? ""): \((try? String(contentsOf: trouble, encoding: .utf8)) ?? "")")
        }
        return answer
    }

    static func folder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ricasso-update-\(UUID())", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Before macOS 27 `codesign` finds a key only in the keychains on the list of the account. That list is not ours to change,
    /// so all of this happens in a home of its own, which has a list of its own.
    private static func seal() -> Seal {
        let place = folder()
        try? FileManager.default.createDirectory(at: place.appending(path: "Library/Preferences"), withIntermediateDirectories: true)
        func file(_ name: String) -> String { place.appending(path: name).path }
        try? "[req]\ndistinguished_name=n\nx509_extensions=e\nprompt=no\n[n]\nCN=Test\n[e]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n"
            .write(toFile: file("request"), atomically: true, encoding: .utf8)
        run("/usr/bin/openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-config", file("request"), "-keyout", file("key"), "-out", file("cert")])
        run("/usr/bin/openssl", ["pkcs12", "-export", "-inkey", file("key"), "-in", file("cert"), "-passout", "pass:test", "-out", file("both.p12")])
        let print = run("/usr/bin/openssl", ["x509", "-in", file("cert"), "-noout", "-fingerprint", "-sha1"])
        let keychain = file("test.keychain-db")
        for step in [
            ["create-keychain", "-p", "test", keychain], ["list-keychains", "-d", "user", "-s", keychain], ["unlock-keychain", "-p", "test", keychain],
            ["import", file("both.p12"), "-k", keychain, "-P", "test", "-T", "/usr/bin/codesign"], ["set-key-partition-list", "-S", "apple-tool:,apple:", "-s", "-k", "test", keychain],
        ] { run("/usr/bin/security", step, home: place) }
        return Seal(home: place, keychain: keychain, fingerprint: String(print.split(separator: "=").last ?? "").filter(\.isHexDigit))
    }

    static func app(_ version: String, in place: URL, by seal: Seal, identifier: String = identifier, needs system: String = "14.0") throws -> URL {
        let app = place.appending(path: "Ricasso.app", directoryHint: .isDirectory)
        let binaries = app.appending(path: "Contents/MacOS", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/usr/bin/true"), to: binaries.appending(path: "Ricasso"))
        let info = ["CFBundleIdentifier": identifier, "CFBundleExecutable": "Ricasso", "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version, "LSMinimumSystemVersion": system]
        try (info as NSDictionary).write(to: app.appending(path: "Contents/Info.plist"))
        run("/usr/bin/codesign", ["--force", "--keychain", seal.keychain, "--sign", seal.fingerprint, "--identifier", identifier, app.path], home: seal.home)
        return app
    }

    static func version(_ app: URL) -> String? { NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
}

/// GitHub, answering from a folder.
private final class FolderWeb: Web {
    var page: URL?
    var archive: URL?
    private(set) var asked: [URL] = []

    func end(of address: URL) async throws -> URL? {
        asked.append(address)
        guard let page else { throw URLError(.notConnectedToInternet) }
        return page
    }

    func download(_ address: URL, to file: URL) async throws {
        asked.append(address)
        guard let archive else { throw URLError(.networkConnectionLost) }
        try FileManager.default.copyItem(at: archive, to: file)
    }
}

@Suite(.serialized) struct SelfUpdateTests {
    private let web = FolderWeb()
    private let place = Workshop.folder()
    private var shelf: URL { place.appending(path: "shelf", directoryHint: .isDirectory) }

    /// The app that is installed and running, as far as the update can tell.
    private func installed(_ version: String = "0.3.0") throws -> (app: URL, update: SelfUpdate) {
        let home = place.appending(path: "Applications", directoryHint: .isDirectory)
        let app = try Workshop.app(version, in: home, by: Workshop.ours)
        // With all the time in the world: the machines on GitHub stand still for a minute now and then.
        return (app, SelfUpdate(current: try #require(Version(version)), app: app, shelf: shelf, rule: Signature.rule(ofAppAt: app), web: web, patience: 900))
    }

    private func offer(_ app: URL, _ change: (URL) throws -> Void = { _ in }) throws {
        let content = Workshop.folder()
        let copy = content.appending(path: "Ricasso.app")
        try FileManager.default.copyItem(at: app, to: copy)
        try change(content)
        web.archive = content.appendingPathExtension("zip")
        Workshop.run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr", content.path, web.archive!.path])
    }

    private func fresh(_ version: String = "0.3.1", by seal: Workshop.Seal = Workshop.ours, identifier: String = Workshop.identifier, needs system: String = "14.0") throws -> URL {
        try Workshop.app(version, in: Workshop.folder(), by: seal, identifier: identifier, needs: system)
    }

    private let next = Version("0.3.1")!

    @Test func `a new version takes the place of the old one, and macOS does not stop it`() async throws {
        let (app, update) = try installed()
        #expect(update.canReplaceItself)
        // The first one came through a browser.
        let mark = "0181;00000000;Safari;"
        #expect(setxattr(app.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0)

        try offer(try fresh())
        try await update.fetch(next)
        #expect(update.waiting == next)
        #expect(Workshop.version(app) == "0.3.0")
        #expect(web.asked.last?.absoluteString == "https://github.com/LUTIISS/ricasso-app/releases/download/v0.3.1/Ricasso.zip")

        try update.install()
        #expect(Workshop.version(app) == "0.3.1")
        #expect(getxattr(app.path, "com.apple.quarantine", nil, 0, 0, 0) == -1)
        #expect(Signature.holds(try #require(Signature.rule(ofAppAt: app)), forAppAt: app))
        #expect(update.waiting == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: app.deletingLastPathComponent().path) == ["Ricasso.app"])
    }

    private func isRefused(_ update: SelfUpdate, _ version: Version) async -> String? {
        do {
            try await update.fetch(version)
            return nil
        } catch {
            return update.waiting == nil ? "\(error)" : "refused, but it is waiting all the same"
        }
    }

    @Test func `an app signed by a stranger is refused, whatever it calls itself`() async throws {
        let (app, update) = try installed()
        try offer(try fresh(by: Workshop.strangers))
        #expect(await isRefused(update, next) == "notOurs")
        #expect(Workshop.version(app) == "0.3.0")
    }

    @Test func `an app that was changed after it was signed is refused`() async throws {
        let (_, update) = try installed()
        try offer(try fresh()) { try "more".write(to: $0.appending(path: "Ricasso.app/Contents/extra"), atomically: true, encoding: .utf8) }
        #expect(await isRefused(update, next) == "notOurs")
    }

    @Test func `another app of ours is not Ricasso`() async throws {
        let (_, update) = try installed()
        try offer(try fresh(identifier: "com.example.other"))
        #expect(await isRefused(update, next) == "notOurs")
    }

    @Test func `nobody is led back to an old version under a new name`() async throws {
        let (_, update) = try installed()
        try offer(try fresh("0.2.0"))
        #expect(await isRefused(update, next) == "wrongVersion")
        #expect(await isRefused(update, Version("0.2.0")!) == "wrongVersion")
    }

    @Test func `a version for a newer macOS is not installed`() async throws {
        let (_, update) = try installed()
        try offer(try fresh(needs: "99.0"))
        #expect(await isRefused(update, next) == "needsNewerSystem(99.0)")
    }

    @Test func `an archive with something else in it is refused, and so is none at all`() async throws {
        let (_, update) = try installed()
        try offer(try fresh()) { try "read me".write(to: $0.appending(path: "Read me.txt"), atomically: true, encoding: .utf8) }
        #expect(await isRefused(update, next) == "strange")
        try "not an archive".write(to: try #require(web.archive), atomically: true, encoding: .utf8)
        #expect(await isRefused(update, next) == "strange")
        web.archive = nil
        #expect(await isRefused(update, next) == "notFetched")
    }

    /// Refused is refused until the app is opened anew. A Mac that is out of breath must not lead to that.
    @Test(arguments: [["/bin/sh", "-c", "exec sleep 60"], ["/usr/bin/there-is-no-such-tool"]])
    func `an archive is not blamed when the Mac does not get round to unpacking it`(unpacker: [String]) async throws {
        let (app, update) = try installed()
        try offer(try fresh())
        let hurried = SelfUpdate(current: update.current, app: app, shelf: shelf, rule: Signature.rule(ofAppAt: app), web: web, unpacker: unpacker, patience: 0.2)
        await #expect(throws: SelfUpdate.Trouble.notFetched) { try await hurried.fetch(next) }
        #expect(hurried.waiting == nil)
        // The next attempt finds the same archive, and it is fine.
        try await update.fetch(next)
        #expect(update.waiting == next)
    }

    /// It is unpacked before anybody knows who has made it.
    @Test func `an archive cannot write anything outside of its folder`() async throws {
        let (_, update) = try installed()
        try offer(try fresh()) { content in
            try "evil".write(to: content.appending(path: "climber"), atomically: true, encoding: .utf8)
            try FileManager.default.createSymbolicLink(at: content.appending(path: "door"), withDestinationURL: place)
        }
        let content = try #require(web.archive).deletingPathExtension()
        for name in ["../climber", "../../climber", "../../../climber", "\(place.path)/climber", "door/climber"] {
            Workshop.run("/usr/bin/tar", ["--format", "zip", "-P", "-c", "-f", try #require(web.archive).path, "-C", content.path, "-s", ",^climber,\(name),", "door", "climber"])
            #expect(await isRefused(update, next) == "strange", "\(name)")
        }
        let climbers = FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.lastPathComponent == "climber" }
        #expect(climbers == [])
    }

    @Test func `what was exchanged while it waited is refused at the last moment`() async throws {
        let (app, update) = try installed()
        try offer(try fresh())
        try await update.fetch(next)
        let waiting = shelf.appending(path: "Ricasso.app")
        try FileManager.default.removeItem(at: waiting)
        try FileManager.default.copyItem(at: try fresh(by: Workshop.strangers), to: waiting)
        #expect(throws: SelfUpdate.Unfit.self) { try update.install() }
        #expect(Workshop.version(app) == "0.3.0")
        #expect(update.waiting == nil)
    }

    @Test func `after the update nothing is left lying around`() async throws {
        let (app, update) = try installed()
        try offer(try fresh())
        try await update.fetch(next)
        // The new version was put there by hand meanwhile.
        let after = SelfUpdate(current: next, app: app, shelf: shelf, rule: Signature.rule(ofAppAt: app), web: web)
        #expect(after.waiting == nil)
        #expect(!FileManager.default.fileExists(atPath: shelf.path))
    }

    @Test func `a build without our certificate, a foreign folder and a disk image are left as they are`() throws {
        let (app, _) = try installed()
        func can(_ url: URL, rule: SecRequirement?) -> Bool { SelfUpdate(current: next, app: url, shelf: shelf, rule: rule, web: web).canReplaceItself }
        let rule = Signature.rule(ofAppAt: app)
        #expect(can(app, rule: rule))
        #expect(!can(app, rule: nil))
        // Belongs to macOS.
        #expect(!can(URL(filePath: "/System/Applications/Calculator.app"), rule: rule))
        #expect(!can(URL(filePath: "/private/var/folders/x/AppTranslocation/1/d/Ricasso.app"), rule: rule))
        // The tests are signed without a certificate.
        #expect(Signature.ownRule == nil)
    }

    @Test(arguments: [
        ("https://github.com/LUTIISS/ricasso-app/releases/tag/v0.4.0", "0.4.0"), ("https://github.com/LUTIISS/ricasso-app/releases", nil),
        // The repository or the account has got another name. Whoever has the app already must hear of new versions all the same.
        ("https://github.com/somebody/ricasso/releases/tag/v0.4.0", "0.4.0"),
        ("https://github.com/login?return_to=releases", nil), ("https://github.com/LUTIISS/ricasso-app/releases/tag/candidate", nil), (nil, nil),
    ] as [(String?, String?)])
    func `the newest version is read off the address GitHub leads to`(page: String?, version: String?) async throws {
        let (_, update) = try installed()
        web.page = page.flatMap { URL(string: $0) }
        let answer = try? await update.newest()
        #expect(answer?.description == version)
        #expect(web.asked == [URL(string: "https://github.com/LUTIISS/ricasso-app/releases/latest")!])
    }
}

@Suite struct SuccessorTests {
    @Test func `the new version is opened only after the old one has quit`() async throws {
        let mark = FileManager.default.temporaryDirectory.appending(path: "opened \(UUID())")
        defer { try? FileManager.default.removeItem(at: mark) }
        // It lives for as long as its input is open.
        let old = Process()
        let input = Pipe()
        old.executableURL = URL(filePath: "/bin/cat")
        old.standardInput = input
        old.standardOutput = FileHandle.nullDevice
        try old.run()
        Successor.call(after: old.processIdentifier, with: ["/usr/bin/touch"], for: mark)
        try await Task.sleep(for: .seconds(1))
        #expect(!FileManager.default.fileExists(atPath: mark.path))
        try input.fileHandleForWriting.close()
        old.waitUntilExit()
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: mark.path) { try await Task.sleep(for: .milliseconds(100)) }
        #expect(FileManager.default.fileExists(atPath: mark.path))
    }
}
