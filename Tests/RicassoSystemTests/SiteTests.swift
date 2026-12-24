import Foundation
import RicassoCore
@testable import RicassoSystem
import Testing

/// The pages in `site` talk about commands and shortcuts. They have to say the ones the app really uses, and the same in
/// both languages.
@Suite struct SiteTests {
    static let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../site").standardized
    static func read(_ path: String) throws -> String { try String(contentsOf: folder.appending(path: path), encoding: .utf8) }

    struct Section {
        let id: String
        let words: String
        /// The numbers that are explained on the drawing. The steps of the first start are only steps.
        var numbers: Int { words.components(separatedBy: "class=\"steps\"")[0].matches(of: /<li>/).count }
    }

    static func sections(_ page: String) -> [Section] {
        page.matches(of: /<section id="(\w+)">([\s\S]*?)<\/section>/).map { Section(id: String($0.1), words: String($0.2)) }
    }

    @Test(arguments: ["ru", "en"])
    func `the commands and the shortcuts on the page are the ones of the app`(language: String) throws {
        let page = try Self.read("\(language)/index.html")
        let command = AdministratorConsent.command(disabled: true).joined(separator: " ").replacingOccurrences(of: "/usr/bin/", with: "")
        #expect(page.contains("<code>sudo \(command)</code>"))
        for command in [Command.mute, .history] { #expect(page.contains("<kbd>\(try #require(command.defaultShortcut).text)</kbd>"), "\(command)") }
    }

    @Test(arguments: ["ru", "en"])
    func `every section shows a screen of the app, and explains as many places on it as it has numbers`(language: String) throws {
        let script = try Self.read("page.js")
        let sections = Self.sections(try Self.read("\(language)/index.html"))
        #expect(sections.count > 5)
        for section in sections {
            let start = try #require(script.range(of: "\n  \(section.id): {"), "\(section.id) has no scene")
            let scene = script[start.upperBound...].components(separatedBy: "\n  }")[0]
            let places = scene.firstMatch(of: /marks: \[(.*?)\]\]/).map { $0.1.count { $0 == "[" } } ?? 0
            #expect(section.numbers == places, "\(section.id)")
        }
    }

    @Test func `both languages tell the same story`() throws {
        let (russian, english) = (try Self.read("ru/index.html"), try Self.read("en/index.html"))
        #expect(Self.sections(russian).map(\.id) == Self.sections(english).map(\.id))
        #expect(Self.sections(russian).map(\.numbers) == Self.sections(english).map(\.numbers))
        // The only Russian words on the English page are the way to the other one.
        let words = english.replacingOccurrences(of: ">По-русски</a>", with: "")
        #expect(words.firstMatch(of: /[А-Яа-яЁё]/) == nil)
        let downloads = { (page: String) in Set(page.matches(of: /https:\/\/github\.com\/[^"]+\.zip/).map { String($0.0) }) }
        #expect(downloads(russian) == ["https://github.com/LUTIISS/ricasso-app/releases/latest/download/Ricasso.zip"])
        #expect(downloads(english) == downloads(russian))
    }

    @Test(arguments: [("ru", "en"), ("en", "ru")])
    func `the strip at the end leads to the author, to the source and to the other language`(language: String, other: String) throws {
        let page = try Self.read("\(language)/index.html")
        let strip = try #require(page.firstMatch(of: /<footer[\s\S]*?<\/footer>/)).0
        for link in ["href=\"https://ssadovskiy.com/\(language)/\"", "href=\"https://github.com/LUTIISS/ricasso-app\"", "class=\"language\" href=\"../\(other)/\" hreflang=\"\(other)\""] {
            #expect(strip.contains(link), "\(link)")
        }
        // The counter knows the way to the other language by its class, and there is only this one.
        #expect(page.matches(of: /class="language"/).count == 1)
    }

    @Test(arguments: ["ru", "en"])
    func `everything the page asks for is there`(language: String) throws {
        let script = try Self.read("page.js")
        let screens = script.matches(of: /(?:screen|then): '([\w-]+)'|message: \['([\w-]+)'/).compactMap { ($0.1 ?? $0.2).map { "shots/\(language)/\($0).avif" } }
        #expect(Set(screens).count > 8)
        let references = try Self.read("\(language)/index.html").matches(of: /(?:src|href)="(\.\.\/[^"#]*)"/).map { String($0.1.dropFirst(3)) }
        #expect(references.count > 5)
        for file in Set(screens + references + ["og/\(language).png"]) { #expect(FileManager.default.fileExists(atPath: Self.folder.appending(path: file).path), "\(file)") }
        // And nothing lies around that nobody looks at.
        let drawn = try FileManager.default.contentsOfDirectory(atPath: Self.folder.appending(path: "shots/\(language)").path).map { "shots/\(language)/\($0)" }
        #expect(Set(drawn).subtracting(screens + references).isEmpty)
    }

    /// The page is published from the repository and not from this Mac. A picture that git ignores would be missing there.
    @Test(arguments: ["shots/ru/panel.avif", "shots/en/panel.avif", "og/ru.png", "og/en.png", "fonts/OpenGostTypeB-Regular.ttf"])
    func `the pictures of the page belong to the repository`(path: String) async throws {
        let root = Self.folder.deletingLastPathComponent().path
        #expect(await Shell.run("/usr/bin/git", ["-C", root, "check-ignore", "--no-index", "--quiet", "site/\(path)"]).status == 1)
    }

    @Test func `the published page knows its own address`() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "ricasso-site-\(UUID())")
        defer { try? FileManager.default.removeItem(at: out) }
        let script = Self.folder.deletingLastPathComponent().appending(path: "Packaging/site.sh").path
        #expect(await Shell.run("/bin/bash", [script, "knife.example", out.path]).status == 0)

        #expect(try String(contentsOf: out.appending(path: "CNAME"), encoding: .utf8) == "knife.example\n")
        // Without it GitHub would treat the page as a blog.
        #expect(FileManager.default.fileExists(atPath: out.appending(path: ".nojekyll").path))
        for path in ["index.html", "ru/index.html", "en/index.html"] {
            #expect(try Self.read(path).contains("SITE_URL"))
            let page = try String(contentsOf: out.appending(path: path), encoding: .utf8)
            #expect(!page.contains("SITE_URL"))
            #expect(page.contains("content=\"https://knife.example/og/"), "\(path)")
            #expect(page.contains("hreflang=\"ru\" href=\"https://knife.example/ru/\""), "\(path)")
        }
    }

    @Test func `the version that goes out next has release notes in both languages`() throws {
        let packaging = Self.folder.deletingLastPathComponent().appending(path: "Packaging")
        let version = try String(contentsOf: packaging.appending(path: "version"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = try String(contentsOf: packaging.appending(path: "notes/\(version).md"), encoding: .utf8).components(separatedBy: "\n---\n")
        #expect(notes.count == 2)
        #expect(notes[0].firstMatch(of: /[А-Яа-яЁё]/) == nil)
        #expect(notes[1].firstMatch(of: /[А-Яа-яЁё]/) != nil)
    }
}
