import CoreGraphics
import RicassoCore
import RicassoStandIns
@testable import RicassoUI
import Testing

@Suite(.serialized) struct DropdownTests {
    let scene = StandInScene()

    /// A list with one line that is switched off, one that stays open and one with further lines.
    func groups(_ note: @escaping (String) -> Void) -> [ChoiceGroup] {
        [
            ChoiceGroup(title: "Одно", choices: [Choice(title: "а") { note("а") }, Choice(title: "б", isEnabled: false) { note("б") }]),
            ChoiceGroup(choices: [
                Choice(title: "в", isOn: true, staysOpen: true) { note("в") },
                Choice(title: "г", more: [ChoiceGroup(choices: [Choice(title: "д") { note("д") }])]),
            ]),
        ]
    }

    @Test func `the arrow of a key opens its list, and a choice closes it`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Подробнее: Не спать")
        #expect(bench.words.contains("Пока не выключу"))
        try await bench.press("2 часа")
        await scene.sleep.settled()
        #expect(scene.sleep.mode == .awake)
        #expect(scene.sleep.limit != .none)
        #expect(!bench.words.contains("Пока не выключу"))
    }

    @Test func `a tick is seen to change, and the list stays`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Подробнее: С крышкой")
        #expect(try !bench.element("Не гасить экран").isSelected)
        try await bench.press("Не гасить экран")
        #expect(scene.sleep.keepsDisplayOn)
        #expect(try bench.element("Не гасить экран").isSelected)
    }

    @Test func `the open apps are one step further, and there is a way back`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Подробнее: Не спать")
        try await bench.press("Пока открыта программа")
        #expect(bench.words.contains("Figma"))
        #expect(!bench.words.contains("2 часа"))
        try await bench.press("Назад")
        #expect(bench.words.contains("2 часа"))
        try await bench.press("Пока открыта программа")
        try await bench.press("Figma")
        await scene.sleep.settled()
        #expect(scene.sleep.limit == .app(AppReference(bundleID: "com.figma.Desktop", name: "Figma")))
    }

    @Test func `the microphones and the outputs are chosen from lists too`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Подробнее: Микрофон")
        #expect(try bench.element("Razer Seiren V2 Pro").isSelected)
        try await bench.press("MacBook Pro")
        #expect(scene.microphone.current?.name == "MacBook Pro")
        try await bench.press("Куда идёт звук")
        try await bench.press("AirPods Max")
        #expect(scene.mixer.output?.name == "AirPods Max")
    }

    @Test func `a click anywhere else closes the list and does nothing more`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        let mute = try bench.element("Микрофон включён").center
        try await bench.press("Подробнее: Не спать")
        // VoiceOver is not led away from an open list either.
        #expect(!bench.words.contains("Микрофон включён"))
        await bench.click(mute)
        #expect(!bench.words.contains("Пока не выключу"))
        #expect(!scene.microphone.isMuted)
        #expect(bench.words.contains("Микрофон включён"))
    }

    @Test func `the same arrow closes its list, another one opens another`() {
        let dropdown = Dropdown()
        dropdown.toggle("один", under: .zero) { [] }
        dropdown.toggle("другой", under: .zero) { [] }
        #expect(dropdown.opened?.name == "другой")
        dropdown.toggle("другой", under: .zero) { [] }
        #expect(!dropdown.isOpen)
    }

    @Test func `a list can be used without the mouse`() {
        var done: [String] = []
        let dropdown = Dropdown()
        dropdown.toggle("список", under: .zero) { groups { done.append($0) } }
        dropdown.handle(.down)
        dropdown.handle(.enter)
        #expect(done == ["а"])
        #expect(!dropdown.isOpen)

        // Over the line that is switched off, into the further lines, back, and out.
        dropdown.toggle("список", under: .zero) { groups { done.append($0) } }
        dropdown.handle(.down)
        dropdown.handle(.down)
        dropdown.handle(.enter)
        #expect(done == ["а", "в"])
        #expect(dropdown.isOpen)
        dropdown.handle(.down)
        dropdown.handle(.forward)
        #expect(dropdown.inside == "г")
        dropdown.handle(.cancel)
        #expect(dropdown.inside == nil && dropdown.isOpen)
        // From the first line up comes the last one.
        dropdown.handle(.up)
        #expect(dropdown.highlighted == 3)
        dropdown.handle(.cancel)
        #expect(!dropdown.isOpen)
    }

    @Test func `a list lies under its key and never leaves the window`() {
        let area = CGSize(width: 716, height: 424)
        let short = [ChoiceGroup(title: "Один", choices: Array(repeating: Choice(title: "строка"), count: 4))]
        let first = DropdownPlace(anchor: CGRect(x: 12, y: 12, width: 165, height: 52), groups: short, isInside: false, area: area)
        #expect(first.frame.minX == 12 && first.frame.minY == 70 && !first.isAbove)
        // The last key is close to the right edge, so its list moves to the left.
        let last = DropdownPlace(anchor: CGRect(x: 539, y: 12, width: 165, height: 52), groups: short, isInside: false, area: area)
        #expect(last.frame.maxX == 704)
        // At the bottom it opens upwards.
        let bottom = DropdownPlace(anchor: CGRect(x: 660, y: 392, width: 40, height: 24), groups: short, isInside: false, area: area)
        #expect(bottom.isAbove && bottom.frame.maxY == 386)
        // A list that is too long is cut and scrolls.
        let long = [ChoiceGroup(choices: Array(repeating: Choice(title: "строка"), count: 40))]
        let cut = DropdownPlace(anchor: CGRect(x: 12, y: 12, width: 165, height: 52), groups: long, isInside: false, area: area)
        #expect(CGRect(origin: .zero, size: area).contains(cut.frame))
    }
}
