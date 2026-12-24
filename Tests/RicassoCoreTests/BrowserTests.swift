import Foundation
import RicassoCore
import RicassoStandIns
import Testing

@Suite struct HistoryBrowserTests {
    let history: ClipHistory
    let browser: HistoryBrowser

    init() {
        let clock = StandInClock()
        history = ClipHistory(store: StandInClips(), now: { clock.now })
        for text in ["четыре", "три", "https://example.com", "один"] {
            clock.advance(by: 1)
            history.add(ClipContents(text: text), source: nil)
        }
        browser = HistoryBrowser(history: history)
    }

    var selected: String? { browser.selected(in: browser.results)?.text }

    @Test func `Enter pastes the newest copy without any choosing`() {
        #expect(browser.handle(.enter) == .paste(history.clips[0], plain: false))
        #expect(browser.handle(.plainEnter) == .paste(history.clips[0], plain: true))
    }

    @Test func `arrows walk the list and stop at its ends`() {
        _ = browser.handle(.up)
        #expect(selected == "один")
        _ = browser.handle(.down)
        #expect(selected == "https://example.com")
        _ = browser.handle(.last)
        _ = browser.handle(.down)
        #expect(selected == "четыре")
        _ = browser.handle(.first)
        #expect(selected == "один")
    }

    @Test func `a digit pastes at once, a digit without a copy does nothing`() {
        #expect(browser.handle(.digit(3)) == .paste(history.clips[2], plain: false))
        #expect(browser.handle(.digit(9)) == nil)
    }

    @Test func `typing starts the choice over`() {
        _ = browser.handle(.down)
        browser.query = "тр"
        #expect(browser.results.map(\.text) == ["три"])
        #expect(selected == "три")
    }

    @Test func `after removing a copy its neighbour is selected`() {
        _ = browser.handle(.down)
        _ = browser.handle(.remove)
        #expect(selected == "три")
        _ = browser.handle(.last)
        _ = browser.handle(.remove)
        #expect(selected == "три")
        #expect(history.clips.map(\.text) == ["один", "три"])
    }

    @Test func `the selection follows a pinned copy to the top`() {
        _ = browser.handle(.last)
        _ = browser.handle(.pin)
        #expect(browser.results.first?.text == "четыре")
        #expect(selected == "четыре")
    }

    @Test func `Tab goes through the kinds and comes around`() {
        _ = browser.handle(.nextKind)
        #expect(browser.kind == .text)
        _ = browser.handle(.nextKind)
        #expect(browser.results.map(\.text) == ["https://example.com"])
        _ = browser.handle(.previousKind)
        _ = browser.handle(.previousKind)
        #expect(browser.kind == nil)
        _ = browser.handle(.previousKind)
        #expect(browser.kind == .files)
    }

    @Test func `every opening starts afresh`() {
        browser.query = "тр"
        _ = browser.handle(.nextKind)
        let before = browser.openings
        browser.open()
        #expect(browser.query.isEmpty)
        #expect(browser.kind == nil)
        #expect(browser.openings == before + 1)
        #expect(selected == "один")
    }

    @Test func `Escape first clears the search, then closes`() {
        browser.query = "тр"
        #expect(browser.handle(.escape) == nil)
        #expect(browser.query.isEmpty)
        #expect(browser.handle(.escape) == .close)
    }

    @Test func `an empty list takes every key calmly`() {
        browser.query = "нет такого"
        for key: HistoryBrowser.Key in [.up, .down, .first, .last, .enter, .plainEnter, .digit(1), .remove, .pin] { #expect(browser.handle(key) == nil) }
        #expect(history.clips.count == 4)
    }
}

@Suite struct PreferencesTests {
    func withDefaults(_ work: (UserDefaults) throws -> Void) rethrows { try work(StandInDefaults.make()) }

    @Test func `what was set is there after a restart`() {
        withDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            preferences.values.batteryFloor = 30
            preferences.values.volumes = ["spotify": .init(volume: 0.4, isMuted: true)]
            preferences.values.microphone.main = .init(id: "razer", name: "Razer")
            preferences.assign(Shortcut(keyCode: 0, modifiers: [.command, .option]), to: .color)
            #expect(Preferences(defaults: defaults).values == preferences.values)
        }
    }

    @Test func `a record from an older version keeps what it knows and gets defaults for the rest`() {
        withDefaults { defaults in
            defaults.set(Data(#"{"batteryFloor": 25, "clipCount": "много"}"#.utf8), forKey: "preferences")
            let values = Preferences(defaults: defaults).values
            #expect(values.batteryFloor == 25)
            #expect(values.clipCount == 200)
            #expect(values.shortcuts[.history] == Command.history.defaultShortcut)
        }
    }

    @Test func `a word from a newer version costs only itself`() throws {
        try withDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            preferences.assign(Shortcut(keyCode: 0, modifiers: [.command, .option]), to: .color)
            let stored = String(decoding: try #require(defaults.data(forKey: "preferences")), as: UTF8.self)
            let newer = stored.replacingOccurrences(of: "\"mute\"", with: "\"teleport\"").replacingOccurrences(of: "\"clipAge\":30", with: "\"clipAge\":365")
            #expect(newer != stored && newer.contains("365"))
            defaults.set(Data(newer.utf8), forKey: "preferences")
            let values = Preferences(defaults: defaults).values
            #expect(values.shortcuts[.color] == Shortcut(keyCode: 0, modifiers: [.command, .option]))
            #expect(values.shortcuts[.history] == Command.history.defaultShortcut)
            #expect(values.shortcuts[.mute] == nil)
            // Nothing is thrown away because of an age nobody understands.
            #expect(values.clipAge == .forever)
        }
    }

    @Test func `the way the app opens is remembered`() {
        withDefaults { defaults in
            Preferences(defaults: defaults).values.opening = .middle
            #expect(Preferences(defaults: defaults).values.opening == .middle)
        }
    }

    @Test func `one combination cannot serve two commands`() {
        withDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            let taken = Command.mute.defaultShortcut
            #expect(!preferences.assign(taken, to: .color))
            #expect(preferences.values.shortcuts[.color] == nil)
            #expect(preferences.assign(nil, to: .mute))
            #expect(preferences.assign(taken, to: .color))
        }
    }
}

@Suite struct LanguageTests {
    @Test func `the first language of the Mac that the app speaks wins, and English is for everybody else`() {
        #expect(Language.preferred(among: ["ru-RU", "en-US"]) == .russian)
        #expect(Language.preferred(among: ["en-GB", "ru-RU"]) == .english)
        #expect(Language.preferred(among: ["kk-KZ", "ru-KZ"]) == .russian)
        #expect(Language.preferred(among: ["de-DE", "fr"]) == .english)
        #expect(Language.preferred(among: []) == .english)
    }

    @Test func `whoever has used the app in Russian finds it in Russian, a newcomer gets the language of the Mac`() throws {
        let old = StandInDefaults.make()
        old.set(Data(#"{"batteryFloor": 25}"#.utf8), forKey: "preferences")
        #expect(Preferences(defaults: old).values.language == .russian)

        let new = StandInDefaults.make()
        let preferences = Preferences(defaults: new)
        #expect(preferences.values.language == .system)
        // And it stays that way after the first change of anything else.
        preferences.values.batteryFloor = 30
        #expect(Preferences(defaults: new).values.language == .system)
        preferences.values.language = .english
        #expect(Preferences(defaults: new).values.language == .english)
    }

    @Test(arguments: [(0, "0 cycles"), (1, "1 cycle"), (2, "2 cycles"), (1200, "1,200 cycles")])
    func `English counts too`(count: Int, words: String) {
        #expect(counted(count, "cycle", "cycles") == words)
    }
}

@Suite struct WordsTests {
    @Test(arguments: [(0, "0 знаков"), (1, "1 знак"), (2, "2 знака"), (5, "5 знаков"), (11, "11 знаков"), (12, "12 знаков"), (21, "21 знак"), (112, "112 знаков")])
    func `numbers agree with their nouns`(count: Int, words: String) {
        #expect(plural(count, "знак", "знака", "знаков") == words)
    }
}
