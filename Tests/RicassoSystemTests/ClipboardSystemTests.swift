import AppKit
import RicassoCore
@testable import RicassoSystem
import Testing

/// Every test gets a pasteboard of its own. The real one belongs to the person at this Mac.
@Suite(.serialized) struct PasteboardTests {
    let pasteboard = NSPasteboard.withUniqueName()
    let notes = AppReference(bundleID: "com.apple.Notes", name: "Заметки")
    let browser = AppReference(bundleID: "com.apple.Safari", name: "Safari")

    func copy(_ text: String, marks: [String] = []) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        marks.forEach { item.setData(Data(), forType: .init($0)) }
        pasteboard.writeObjects([item])
    }

    @Test func `what was read is written back type by type`() throws {
        let contents = ClipContents(items: [
            .init([
                .init(type: "com.figma.private", data: Data([1, 2, 3])), .init(type: PasteboardType.html, data: Data("<b>а</b>".utf8)),
                .init(type: PasteboardType.text, data: Data("а".utf8)),
            ]),
            .init([.init(type: PasteboardType.text, data: Data("б".utf8))]),
        ])
        Pasteboard.write(contents, to: pasteboard)
        var read = try #require(Pasteboard.read(pasteboard))
        read.items[0].representations.removeAll { $0.type == PasteboardType.ownMark }
        #expect(read == contents)
        // macOS joins the items the same way `plainText` does.
        #expect(pasteboard.string(forType: .string) == contents.plainText)
        #expect(Pasteboard.types(on: pasteboard).contains(PasteboardType.ownMark))
    }

    @Test func `the uncompressed twin of a picture is dropped`() throws {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(Data([1]), forType: .png)
        item.setData(Data(count: 1000), forType: .tiff)
        pasteboard.writeObjects([item])
        #expect(try #require(Pasteboard.read(pasteboard)).byteCount == 1)
    }

    @Test func `too much is not read at all`() {
        copy(String(repeating: "а", count: 100))
        #expect(Pasteboard.read(pasteboard, limit: 199) == nil)
        #expect(Pasteboard.read(pasteboard, limit: 200) != nil)
    }

    /// A change is read on the second look, see `PasteboardWatcher.check`.
    func look(_ watcher: PasteboardWatcher) {
        watcher.check()
        watcher.check()
    }

    @Test func `the watcher notices copies, once each`() {
        var copies: [String?] = []
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [notes] in [notes] }) { contents, source in
            copies.append(contents.plainText)
            #expect(source == notes)
        }
        copy("один")
        look(watcher)
        look(watcher)
        copy("два")
        look(watcher)
        #expect(copies == ["один", "два"])
    }

    @Test func `a copy caught halfway is read when it is complete`() {
        var copies: [ClipContents] = []
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { contents, _ in copies.append(contents) }
        // The counter moves here, and never again until the next copy.
        pasteboard.declareTypes([], owner: nil)
        look(watcher)
        #expect(copies.isEmpty)
        pasteboard.addTypes([.html], owner: nil)
        pasteboard.setString("<b>Заголовок</b>", forType: .html)
        watcher.check()
        pasteboard.addTypes([.string], owner: nil)
        pasteboard.setString("Заголовок", forType: .string)
        look(watcher)
        #expect(copies.count == 1)
        #expect(copies.first?.plainText == "Заголовок")
        #expect(copies.first?.items.first?[PasteboardType.html] != nil)
    }

    @Test func `passwords, ignored apps and our own writes pass unnoticed`() {
        var copies = 0
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [notes] in [notes] }) { _, _ in copies += 1 }
        copy("пароль", marks: ["org.nspasteboard.ConcealedType"])
        look(watcher)
        Pasteboard.write(ClipContents(text: "наше"), to: pasteboard)
        look(watcher)
        watcher.ignoredApps = [notes.bundleID]
        copy("заметка")
        look(watcher)
        #expect(copies == 0)
    }

    @Test func `a password from Safari or the Passwords app is not remembered, although it looks like any text`() {
        // If this fails, macOS has renamed its flag, and such passwords would be stored in the open. Do not ship.
        #expect(Pasteboard.knowsSensitiveCopies)
        var copies = 0
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [browser] in [browser] }) { _, _ in copies += 1 }
        pasteboard.clearContents()
        Pasteboard.markSensitive(pasteboard)
        pasteboard.setString("correct horse battery staple", forType: .string)
        #expect(!Pasteboard.types(on: pasteboard).contains { $0.contains("oncealed") })
        look(watcher)
        #expect(copies == 0)
        copy("обычный текст")
        look(watcher)
        #expect(copies == 1)
    }

    @Test func `an ignored app stays ignored after a quick switch to another one`() {
        let clock = Moment()
        let front = FrontApps(now: { clock.now })
        var copies: [AppReference?] = []
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { front.recent }) { _, source in copies.append(source) }
        watcher.ignoredApps = [notes.bundleID]
        front.activated(notes)
        clock.now += 60
        copy("тайна")
        clock.now += 0.1
        front.activated(browser)
        clock.now += 0.2
        look(watcher)
        #expect(copies.isEmpty)
        // Without the ban the copy belongs to the app it was made in.
        watcher.ignoredApps = []
        front.activated(notes)
        clock.now += 60
        copy("не тайна")
        front.activated(browser)
        clock.now += 0.2
        look(watcher)
        #expect(copies == [notes])
        // Once some time has passed, a copy belongs to whoever is in front.
        clock.now += 1
        copy("из браузера")
        look(watcher)
        #expect(copies == [notes, browser])
    }

    private final class Moment {
        var now = Date(timeIntervalSinceReferenceDate: 0)
    }

    @Test func `what was copied before the start is not remembered, what was copied right before a pause is`() {
        var copies: [String?] = []
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { contents, _ in copies.append(contents.plainText) }
        copy("пока было выключено")
        watcher.start()
        defer { watcher.stop() }
        look(watcher)
        #expect(copies.isEmpty)
        copy("только что")
        watcher.pause()
        #expect(copies == ["только что"])
        copy("в паузе")
        look(watcher)
        watcher.resume(seen: pasteboard.changeCount)
        look(watcher)
        #expect(copies == ["только что"])
        copy("после")
        look(watcher)
        #expect(copies == ["только что", "после"])
    }

    @Test func `the watcher sees a copy by itself within half a second`() {
        var copies = 0
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { _, _ in copies += 1 }
        watcher.start()
        defer { watcher.stop() }
        copy("сама")
        let end = Date.now.addingTimeInterval(1.5)
        while copies == 0, Date.now < end { RunLoop.main.run(until: .now + 0.02) }
        #expect(copies == 1)
    }

    // MARK: Editing the selection

    /// An app in front with some text selected in it.
    final class Editor {
        var selection: String?
        private(set) var pasted: [String] = []
        let pasteboard: NSPasteboard

        init(selection: String?, pasteboard: NSPasteboard) {
            self.selection = selection
            self.pasteboard = pasteboard
        }

        func copy() {
            guard let selection else { return }
            pasteboard.clearContents()
            pasteboard.setString(selection, forType: .string)
        }

        func paste() { pasted.append(pasteboard.string(forType: .string) ?? "") }
    }

    func selectionEditor(_ editor: Editor, watcher: PasteboardWatcher) -> SelectionEditor {
        SelectionEditor(pasteboard: pasteboard, watcher: watcher, copy: { editor.copy() }, paste: { editor.paste() })
    }

    @Test func `the selected text is replaced and the pasteboard is as it was`() async {
        copy("что-то важное")
        var remembered = 0
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { _, _ in remembered += 1 }
        let app = Editor(selection: "ghbdtn", pasteboard: pasteboard)
        let outcome = await selectionEditor(app, watcher: watcher).edit { KeyboardLayout.standard.fix($0)?.text }
        #expect(outcome == .replaced("привет"))
        #expect(app.pasted == ["привет"])
        #expect(pasteboard.string(forType: .string) == "что-то важное")
        look(watcher)
        #expect(remembered == 0)
    }

    @Test func `pressed twice in a hurry, the second press is ignored and nothing is lost`() async {
        copy("что-то важное")
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { _, _ in }
        let app = Editor(selection: "ghbdtn", pasteboard: pasteboard)
        let editor = selectionEditor(app, watcher: watcher)
        async let first = editor.edit { KeyboardLayout.standard.fix($0)?.text }
        async let second = editor.edit { KeyboardLayout.standard.fix($0)?.text }
        let outcomes = await [first, second]
        #expect(outcomes.contains(.replaced("привет")))
        #expect(outcomes.contains(.busy))
        #expect(app.pasted == ["привет"])
        #expect(pasteboard.string(forType: .string) == "что-то важное")
    }

    @Test func `something copied in the meantime is worth more than the old contents`() async {
        copy("старое")
        var remembered: [String?] = []
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { contents, _ in remembered.append(contents.plainText) }
        let app = Editor(selection: "ghbdtn", pasteboard: pasteboard)
        let editor = SelectionEditor(pasteboard: pasteboard, watcher: watcher, copy: { app.copy() }, paste: {
            app.paste()
            copy("новое")
        })
        _ = await editor.edit { KeyboardLayout.standard.fix($0)?.text }
        #expect(pasteboard.string(forType: .string) == "новое")
        look(watcher)
        #expect(remembered == ["новое"])
    }

    @Test func `a password on the pasteboard stays a password after we have borrowed it`() async {
        pasteboard.clearContents()
        Pasteboard.markSensitive(pasteboard)
        pasteboard.setString("секрет", forType: .string)
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { _, _ in }
        let app = Editor(selection: "ghbdtn", pasteboard: pasteboard)
        _ = await selectionEditor(app, watcher: watcher).edit { KeyboardLayout.standard.fix($0)?.text }
        #expect(pasteboard.string(forType: .string) == "секрет")
        #expect(Pasteboard.isSensitive(pasteboard))
    }

    @Test func `text that arrives late is waited for`() async {
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { _, _ in }
        var pasted = 0
        let editor = SelectionEditor(pasteboard: pasteboard, watcher: watcher, copy: { [pasteboard] in
            pasteboard.declareTypes([], owner: nil)
            Task {
                try? await Task.sleep(for: .milliseconds(120))
                pasteboard.addTypes([.string], owner: nil)
                pasteboard.setString("ghbdtn", forType: .string)
            }
        }, paste: { pasted += 1 })
        #expect(await editor.edit { KeyboardLayout.standard.fix($0)?.text } == .replaced("привет"))
        #expect(pasted == 1)
    }

    @Test func `with nothing selected nothing is pasted`() async {
        copy("что-то важное")
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { _, _ in }
        let app = Editor(selection: nil, pasteboard: pasteboard)
        let before = pasteboard.changeCount
        #expect(await selectionEditor(app, watcher: watcher).edit { $0 + "!" } == .nothingSelected)
        #expect(app.pasted.isEmpty)
        // Not even rewritten: the app that owns the contents would lose them.
        #expect(pasteboard.changeCount == before)
        #expect(pasteboard.string(forType: .string) == "что-то важное")

        // The same when the contents came from our own history.
        Pasteboard.write(ClipContents(text: "из истории"), to: pasteboard)
        let own = pasteboard.changeCount
        #expect(await selectionEditor(app, watcher: watcher).edit { $0 + "!" } == .nothingSelected)
        #expect(pasteboard.changeCount == own)
    }

    @Test func `text that needs no change is left alone`() async {
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { _, _ in }
        let app = Editor(selection: "12345", pasteboard: pasteboard)
        #expect(await selectionEditor(app, watcher: watcher).edit { KeyboardLayout.standard.fix($0)?.text } == .nothingToChange)
        #expect(app.pasted.isEmpty)
    }

    @Test func `pasting without formatting gives the app plain text and keeps the rich one`() async throws {
        let rich = ClipContents(items: [.init([
            .init(type: PasteboardType.html, data: Data("<b>Заголовок</b>".utf8)), .init(type: PasteboardType.text, data: Data("Заголовок".utf8)),
        ])])
        Pasteboard.write(rich, to: pasteboard)
        let watcher = PasteboardWatcher(pasteboard: pasteboard, recentApps: { [] }) { _, _ in }
        var seen: [NSPasteboard.PasteboardType] = []
        let editor = SelectionEditor(pasteboard: pasteboard, watcher: watcher, copy: {}, paste: { [pasteboard] in seen = pasteboard.types ?? [] })
        await editor.paste(try #require(rich.withoutFormatting))
        #expect(!seen.contains(.html))
        #expect(seen.contains(.string))
        #expect(pasteboard.data(forType: .html) == Data("<b>Заголовок</b>".utf8))
    }
}

/// macOS loads the model for text when it has the memory for it, and on a virtual Mac with macOS 27 it never does. That says nothing
/// about Ricasso, everything else would.
private func whereTheModelLoads(_ body: () async throws -> Void) async throws {
    try await withKnownIssue("macOS does not load the model for text", isIntermittent: true) { try await body() } matching: { issue in
        issue.error.map { "\($0)".contains("e5rt") } ?? false
    }
}

/// One after another, as in the app. Several at once on a Mac that is short of memory, and macOS refuses to load the model.
@Suite(.serialized) struct ScreenToolsTests {
    /// Black text on white, the way it looks on a screen.
    func picture(of text: String) throws -> CGImage {
        let size = NSSize(width: 900, height: 200)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        (text as NSString).draw(at: NSPoint(x: 30, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        return try #require(bitmap.cgImage)
    }

    @Test func `text on the screen is read in Russian and in English`() async throws {
        try await whereTheModelLoads {
            let text = try await ScreenText.recognize(picture(of: "Крышку можно закрыть\nBuild finished"))
            #expect(text.contains("Крышку можно закрыть"))
            #expect(text.contains("Build finished"))
        }
    }

    @Test func `text is read without the neural engine too, for the moments when it refuses`() async throws {
        try await whereTheModelLoads {
            let text = try await ScreenText.recognize(picture(of: "Крышку можно закрыть"), onProcessor: true)
            #expect(text.contains("Крышку можно закрыть"))
        }
    }

    @Test func `an empty part of the screen gives nothing`() async throws {
        try await whereTheModelLoads {
            let text = try await ScreenText.recognize(picture(of: ""))
            #expect(text.isEmpty)
        }
    }

    @Test func `a picked color is written as in Figma`() {
        #expect(ScreenColor.code(of: NSColor(srgbRed: 95 / 255, green: 103 / 255, blue: 68 / 255, alpha: 1))?.hex == "#5F6744")
    }
}

/// The crosshair belongs to macOS and wants a hand. Here the shell plays both, and gets the file to write to.
@Suite struct CrosshairTests {
    private func capture(_ script: String) async -> CGImage? { await ScreenText.capture(with: ["/bin/sh", "-c", script]) }

    /// Every other command is given up after ten seconds. Whoever looks for the right place first may need longer.
    @Test func `nobody is hurried while framing a part of the screen`() async {
        let image = await capture("sleep 12; cp '\(SiteTests.folder.appending(path: "icon.png").path)' \"$0\"")
        #expect(image != nil)
    }

    @Test func `Escape brings nothing`() async {
        #expect(await capture("exit 0") == nil)
    }
}

@Suite struct KeyboardTests {
    @Test func `pasting lets go of every key it has pressed, and of Command last`() throws {
        let strokes = Typist.strokes(with: 9)
        #expect(strokes.map(\.key) == [55, 9, 9, 55])
        #expect(strokes.map(\.isDown) == [true, true, false, false])
        // The letter comes while Command is down, and afterwards nothing is.
        #expect(strokes.map(\.flags) == [.maskCommand, .maskCommand, .maskCommand, []])
        #expect(try strokes.map { try #require($0.event(from: nil)).type } == [.flagsChanged, .keyDown, .keyUp, .flagsChanged])
    }

    @Test(.enabled("needs a Latin and a Cyrillic layout switched on") { await InputSources.pairedLayout() != nil })
    func `the layouts of this Mac agree on where the letters are`() throws {
        let layout = try #require(InputSources.pairedLayout())
        #expect(layout.fix("ghbdtn")?.text == "привет")
        #expect(layout.fix("руддщ")?.text == "hello")
    }

    @Test func `a combination that is already taken is reported`() throws {
        // Nobody uses this one, and it is given back right away.
        let shortcut = Shortcut(keyCode: 80, modifiers: [.command, .control, .option, .shift])
        let first = Hotkeys { _ in }
        let second = Hotkeys { _ in }
        try first.set(shortcut, for: .mute)
        #expect(throws: Hotkeys.Failure.taken) { try second.set(shortcut, for: .history) }
        try first.set(nil, for: .mute)
        try second.set(shortcut, for: .history)
        try second.set(nil, for: .history)
    }

    @Test func `modifiers reach the system unchanged`() {
        #expect(Shortcut.Modifiers([.command, .control]).carbon == 0x1100)
        #expect(Shortcut.Modifiers([.shift, .option]).carbon == 0x0A00)
    }
}
