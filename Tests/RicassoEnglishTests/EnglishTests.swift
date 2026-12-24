import Foundation
import RicassoCore
import RicassoStandIns
@testable import RicassoUI
import SwiftUI
import Testing

/// Every screen once more, in English. The bench reads out all the words, and none of them may be Russian.
@Suite(.serialized) struct EnglishTests {
    let scene: StandInScene

    init() {
        Language.current = .english
        scene = StandInScene()
    }

    func russian(_ words: [String]) -> [String] { words.filter { $0.contains(/[А-Яа-яЁё]/) } }

    @Test func `the panel speaks English, whatever state it is in`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        #expect(russian(bench.words).isEmpty)
        #expect(bench.words.contains("87 cycles") || bench.words.contains { $0.contains("87 cycles") })
        try await bench.press("Stay awake with the lid closed")
        await scene.sleep.settled()
        scene.frozen.freeze("com.figma.Desktop")
        scene.warmUp.refresh()
        await bench.settle()
        #expect(try bench.element("Stay awake with the lid closed").value == "no time limit")
        #expect(try bench.element("Wake the frozen apps").value == "Figma is frozen")
        try await bench.press("Microphone on")
        #expect(bench.words.contains("Microphone muted"))
        #expect(russian(bench.words).isEmpty)
    }

    @Test func `questions, warnings and empty places speak English`() async throws {
        scene.power.canDisableSleep = false
        scene.sound.capturePermission = .notAsked
        scene.mixer.refresh()
        scene.mixer.setVolume(0.4, for: "com.google.Chrome")
        scene.sleep.choose(.awakeLidClosed)
        scene.history.intake = .blocked
        #expect(russian(Bench(PanelView(model: scene.model)).words).isEmpty)

        let empty = StandInScene(apps: [], settings: [:], filled: false)
        empty.microphones.microphones = []
        empty.microphones.currentID = nil
        empty.microphones.onChange()
        #expect(russian(Bench(PanelView(model: empty.model)).words).isEmpty)
        #expect(russian(Bench(PanelView(model: empty.model(invitation: LoginInvitation(isOpen: true)))).words).isEmpty)
    }

    @Test(arguments: ["Stay awake", "Lid closed", "Microphone", "Warm-up"])
    func `the lists behind the arrows speak English`(title: String) async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("More: \(title)")
        #expect(russian(bench.words).isEmpty)
    }

    @Test(arguments: Page.allCases)
    func `every page of the window speaks English`(page: Page) async {
        let navigation = Navigation()
        navigation.page = page
        await scene.programs.load()
        await scene.programs.select(scene.disk.apps[6])
        await scene.programs.measured()
        let bench = Bench(MainView(model: scene.model, settings: SettingsActions(), navigation: navigation).frame(width: 960, height: 620))
        await bench.settle(0.3)
        #expect(bench.words.count > 8)
        // The two names of the language are there for whoever has landed in the wrong one.
        #expect(russian(bench.words).filter { $0 != "Язык · Language" && $0 != "Русский" }.isEmpty)
    }

    @Test func `removing speaks English from the search to the way back`() async {
        let page = { [scene] in Bench(ProgramsPage(programs: scene.programs, monitor: scene.monitor, actions: scene.model.actions).frame(width: 760, height: 560)) }
        scene.disk.seesEverything = false
        await scene.programs.load()
        #expect(russian(page().words).isEmpty)
        for section in [Programs.Section.leftovers, .caches] {
            await scene.programs.open(section)
            await scene.programs.measured()
            #expect(russian(page().words).isEmpty, "\(section)")
        }
        await scene.programs.open(.apps)
        await scene.programs.select(scene.disk.apps[6])
        await scene.programs.measured()
        scene.disk.locked = [scene.disk.traces["/Applications/Sketch.app"]![1].path]
        await scene.programs.removeChosen()
        #expect(russian(page().words).isEmpty)
    }

    @Test(arguments: SettingsPage.Pane.allCases)
    func `every part of the settings speaks English`(pane: SettingsPage.Pane) async {
        var actions = SettingsActions()
        actions.updates = Updates(system: StandInUpdates(waiting: "0.3.1"))
        let bench = Bench(SettingsPage(preferences: scene.model.preferences, actions: actions, pane: pane).frame(width: 760, height: 560))
        await bench.settle()
        #expect(russian(bench.words).filter { $0 != "Язык · Language" && $0 != "Русский" }.isEmpty)
    }

    @Test func `the clipboard history speaks English about every kind of copy`() async {
        scene.history.add(ClipContents(PasteboardType.html, Data("<!--(figma)-->".utf8)), source: AppReference(bundleID: "com.figma.Desktop", name: "Figma"))
        let browser = HistoryBrowser(history: scene.history)
        let bench = Bench(HistoryView(browser: browser, thumbnails: scene.model.thumbnails, contents: { [scene] in scene.history.contents(of: $0.id) }, perform: { _ in }))
        for clip in scene.history.clips {
            browser.select(clip.id)
            await bench.settle()
            #expect(russian(bench.words).isEmpty, "\(clip.kind)")
        }
        #expect(scene.history.clips.first { $0.kind == .object }?.spoken == "Object from Figma")
        #expect(scene.history.clips.first { $0.kind == .image }?.spoken == "Picture 480 × 300")
        #expect(russian(scene.history.clips.map(\.spoken)).isEmpty)
        browser.query = "nothing like this"
        await bench.settle()
        #expect(russian(bench.words).isEmpty)
    }

    @Test func `numbers and dates are written the English way`() {
        #expect(Int64(18_743_000_000).fileWords == "18.7 GB")
        #expect(1_240_000.0.speedWords == "1.2 MB/s")
        #expect(80.percent == "80%")
        #expect(0.034.finePercent == "3.4%")
        #expect(12.4.oneDigit == "12.4")
    }
}
