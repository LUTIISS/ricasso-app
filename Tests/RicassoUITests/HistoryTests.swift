import AppKit
import RicassoCore
import RicassoStandIns
@testable import RicassoUI
import SwiftUI
import Testing

@Suite(.serialized) struct HistoryWindowTests {
    let scene = StandInScene()
    let browser: HistoryBrowser

    init() { browser = HistoryBrowser(history: scene.history) }

    func view(_ perform: @escaping (HistoryBrowser.Action) -> Void = { _ in }) -> HistoryView {
        HistoryView(browser: browser, thumbnails: scene.model.thumbnails, contents: { [scene] in scene.history.contents(of: $0.id) }, perform: perform)
    }

    @Test func `the footer does what its words say to the selected copy`() async throws {
        var actions: [HistoryBrowser.Action] = []
        let bench = Bench(view { actions.append($0) })
        let first = scene.history.clips[0]
        try await bench.press("Вставить, ↩")
        try await bench.press("Без оформления, ⇧ ↩")
        #expect(actions == [.paste(first, plain: false), .paste(first, plain: true)])
        try await bench.press("Закрепить, ⌘ P")
        #expect(scene.history.clips[0].isPinned)
        #expect(bench.words.contains("Открепить, ⌘ P"))
        try await bench.press("Удалить, ⌘ ⌫")
        #expect(!scene.history.clips.contains { $0.id == first.id })
    }

    @Test func `the kinds filter the list`() async throws {
        let bench = Bench(view())
        try await bench.press("Цвета")
        #expect(browser.results.map(\.text) == ["#3B5B92"])
        #expect(try bench.element("Цвета").isSelected)
        try await bench.press("Всё")
        #expect(browser.results.count == scene.history.clips.count)
    }

    @Test func `the whole text and its origin are on the right`() async {
        let long = String(repeating: "слово ", count: 1000) + "конец"
        scene.history.add(ClipContents(text: long), source: AppReference(bundleID: "ru.keepcoder.Telegram", name: "Telegram"))
        let bench = Bench(view())
        await bench.settle()
        #expect(bench.words.contains { $0.hasSuffix("конец") })
        #expect(bench.words.contains { $0.hasPrefix("Telegram, ") && $0.hasSuffix("005 знаков") })
    }

    @Test func `a closed door is explained in the history window too`() {
        let empty = StandInScene(filled: false)
        for (intake, words) in [(ClipHistory.Intake.blocked, "macOS не показывает Ricasso, что ты копируешь"), (.paused, "Запоминание выключено")] {
            let bench = Bench(HistoryView(browser: HistoryBrowser(history: empty.history), intake: intake, thumbnails: empty.model.thumbnails, contents: { _ in nil }, perform: { _ in }))
            #expect(bench.words.contains(words))
        }
    }

    @Test func `an address is written once, with a mail link too`() {
        #expect(LinkParts("mailto:me@example.com").host == "me@example.com")
        #expect(LinkParts("mailto:me@example.com").path.isEmpty)
        #expect(LinkParts("https://www.example.com/a?b=1").host == "example.com")
        #expect(LinkParts("https://www.example.com/a?b=1").path == "/a?b=1")
    }

    @Test func `only what arrives whole can be dragged`() {
        func clip(_ kind: Clip.Kind, _ text: String) -> Clip { Clip(kind: kind, text: text, fingerprint: "", byteCount: 1) }
        #expect(clip(.files, "a.pdf").canBeDragged)
        #expect(!clip(.files, "a.pdf\nb.pdf").canBeDragged)
        #expect(!clip(.object, "Объект из Figma").canBeDragged)
        #expect(clip(.text, "две\nстроки").canBeDragged)
    }

    @Test func `nothing found is not a dead end`() {
        browser.query = "такого нет"
        let bench = Bench(view())
        #expect(bench.words.contains("Ничего не нашлось"))
    }

    @Test func `an empty history says what will appear here`() {
        let empty = StandInScene(filled: false)
        let bench = Bench(HistoryView(browser: HistoryBrowser(history: empty.history), thumbnails: empty.model.thumbnails, contents: { _ in nil }, perform: { _ in }))
        #expect(bench.words.contains("Здесь появится всё, что ты скопируешь"))
    }

    // MARK: Keys

    private nonisolated static let command = NSEvent.ModifierFlags.command.rawValue
    private nonisolated static let shift = NSEvent.ModifierFlags.shift.rawValue
    /// Arrow keys come with these two on real keyboards.
    private nonisolated static let arrow = NSEvent.ModifierFlags([.numericPad, .function]).rawValue

    @Test(arguments: [
        (126, 0, .up), (125, 0, .down), (125, arrow, .down), (36, 0, .enter), (76, 0, .enter), (36, shift, .plainEnter),
        (18, command, .digit(1)), (25, command, .digit(9)), (51, command, .remove), (35, command, .pin), (48, 0, .nextKind),
        (48, shift, .previousKind), (53, 0, .escape),
    ] as [(UInt16, UInt, HistoryBrowser.Key)])
    func `keys of the list are recognized`(code: UInt16, flags: UInt, key: HistoryBrowser.Key) {
        #expect(HistoryBrowser.Key(keyCode: code, flags: .init(rawValue: flags)) == key)
    }

    @Test(arguments: [(0, 0), (18, 0), (51, 0), (0, command), (8, command), (9, command), (35, command | shift)] as [(UInt16, UInt)])
    func `keys of the search field are left to it`(code: UInt16, flags: UInt) {
        #expect(HistoryBrowser.Key(keyCode: code, flags: .init(rawValue: flags)) == nil)
    }
}

@Suite struct RecorderTests {
    @Test func `a combination is recorded, a bare letter is not`() {
        #expect(ShortcutRecorder.reading(keyCode: 9, flags: [.command, .control]) == .shortcut(Shortcut(keyCode: 9, modifiers: [.command, .control])))
        #expect(ShortcutRecorder.reading(keyCode: 9, flags: []) == .notAllowed)
        #expect(ShortcutRecorder.reading(keyCode: 9, flags: .shift) == .notAllowed)
        #expect(ShortcutRecorder.reading(keyCode: 122, flags: .function) == .shortcut(Shortcut(keyCode: 122, modifiers: [])))
    }

    @Test func `Escape cancels and Delete clears, but both can be part of a combination`() {
        #expect(ShortcutRecorder.reading(keyCode: 53, flags: []) == .cancel)
        #expect(ShortcutRecorder.reading(keyCode: 51, flags: []) == .remove)
        #expect(ShortcutRecorder.reading(keyCode: 117, flags: .function) == .remove)
        #expect(ShortcutRecorder.reading(keyCode: 51, flags: [.command, .option]) == .shortcut(Shortcut(keyCode: 51, modifiers: [.command, .option])))
    }
}

@Suite struct ThemeTests {
    /// Red, green and blue as they arrive on the screen.
    struct Paint {
        var parts: [Double]

        init(_ parts: [Double]) { self.parts = parts }

        /// The color laid over what is behind it.
        init(_ color: Color, over back: Paint) {
            let color = NSColor(color).usingColorSpace(.sRGB)!
            parts = zip([color.redComponent, color.greenComponent, color.blueComponent], back.parts).map { $0 * color.alphaComponent + $1 * (1 - color.alphaComponent) }
        }

        var luminance: Double {
            let linear = parts.map { $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }

        func contrast(with other: Paint) -> Double { (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05) }
    }

    /// The brightest the glass ever gets: its lit corner in front of a white page. The blur behind it is dark by itself.
    static let bright = Paint(Theme.glassTop.opacity(Glass.tint.top), over: Paint([0.46, 0.46, 0.48]))
    static let dark = Paint(Theme.glassBottom.opacity(Glass.tint.bottom), over: Paint([0, 0, 0]))

    @Test func `everything can be read, whatever is behind the glass`() {
        for glass in [Self.bright, Self.dark, Paint(Theme.ground, over: Self.dark)] {
            let tile = Paint(Theme.tile, over: glass)
            let key = Paint(Theme.key, over: tile)
            let well = Paint(Theme.well, over: glass)
            let on = Paint(Theme.lit, over: glass)
            let off = Paint(Theme.silenced, over: glass)
            let pairs: [(String, Color, Paint, Double)] = [
                ("text", Theme.ink, tile, 4.5), ("quiet text", Theme.inkMuted, tile, 4.5), ("text on a key", Theme.ink, key, 4.5),
                ("quiet text on a key", Theme.inkMuted, key, 4.5), ("quiet text in a well", Theme.inkMuted, well, 4.5),
                ("the state of a lit key", Theme.accent, on, 4.5), ("the state of a silencing key", Theme.alert, off, 4.5),
                ("a warning", Theme.amber, tile, 4.5), ("a graph", Theme.accent, tile, 3), ("the second curve", Theme.teal, tile, 3),
                ("the third curve", Theme.violet, tile, 3), ("the foot of a fader", Theme.accentDeep, tile, 2),
            ]
            for (name, front, back, minimum) in pairs {
                let contrast = Paint(front, over: back).contrast(with: back)
                #expect(contrast >= minimum, "\(name): \(contrast)")
            }
        }
        #expect(Paint(Theme.onAccent, over: Self.dark).contrast(with: Paint(Theme.accent, over: Self.dark)) >= 4.5)
        #expect(Paint(Theme.onAlert, over: Self.dark).contrast(with: Paint(Theme.alert, over: Self.dark)) >= 4.5)
    }
}
