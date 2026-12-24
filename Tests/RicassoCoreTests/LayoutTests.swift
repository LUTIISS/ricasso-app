import RicassoCore
import Testing

@Suite struct KeyboardLayoutTests {
    let layout = KeyboardLayout.standard

    @Test(arguments: [
        ("ghbdtn", "привет"), ("Ghbdtn? rfr ltkf&", "Привет, как дела?"), ("руддщ", "hello"), ("cj,frf", "собака"), (";bpym", "жизнь"),
        ("`krf", "ёлка"), ("зкште", "print"),
    ])
    func `text typed in the wrong layout is rewritten`(typed: String, meant: String) {
        #expect(layout.fix(typed)?.text == meant)
    }

    @Test func `the direction follows the letters that prevail`() {
        #expect(layout.fix("ghbdtn, это я")?.script == .cyrillic)
        #expect(layout.fix("руддщ world и мир")?.script == .latin)
    }

    @Test(arguments: ["", "12345", "+7 900 000-00-00", "🙂"])
    func `there is nothing to fix without letters`(text: String) {
        #expect(layout.fix(text) == nil)
    }

    @Test func `what is not on the letter keys stays as it is`() {
        #expect(layout.fix("ntcn 123 +=")?.text == "тест 123 +=")
    }

    @Test func `there and back again`() {
        let words = "съешь же ещё этих мягких французских булок да выпей чаю"
        #expect(layout.convert(layout.convert(words, to: .latin), to: .cyrillic) == words)
    }
}

@Suite struct ShortcutTests {
    @Test func `a shortcut is written the way macOS writes it`() {
        #expect(Shortcut(keyCode: 9, modifiers: [.command, .control]).text == "⌃⌘V")
        #expect(Shortcut(keyCode: 46, modifiers: [.command, .shift, .option, .control]).keys == ["⌃", "⌥", "⇧", "⌘", "M"])
        #expect(Shortcut(keyCode: 122, modifiers: []).text == "F1")
    }

    @Test func `a combination that would type a letter is not allowed`() {
        #expect(!Shortcut(keyCode: 0, modifiers: []).isAllowed)
        #expect(!Shortcut(keyCode: 0, modifiers: [.shift]).isAllowed)
        #expect(!Shortcut(keyCode: 0, modifiers: [.option]).isAllowed)
        #expect(Shortcut(keyCode: 0, modifiers: [.command]).isAllowed)
        #expect(Shortcut(keyCode: 122, modifiers: []).isAllowed)
    }

    @Test func `default shortcuts do not repeat`() {
        let shortcuts = Command.allCases.compactMap(\.defaultShortcut)
        #expect(Set(shortcuts).count == shortcuts.count)
    }
}
