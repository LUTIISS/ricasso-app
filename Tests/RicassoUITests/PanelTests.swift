import RicassoCore
import RicassoStandIns
@testable import RicassoUI
import SwiftUI
import Testing

@Suite(.serialized) struct SleepPanelTests {
    let scene = StandInScene()

    @Test func `one press keeps the Mac awake, one more lets it sleep`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Не спать")
        #expect(scene.sleep.mode == .awake)
        #expect(try bench.element("Не спать").value == "без срока")
        #expect(try bench.element("Не спать").isSelected)
        try await bench.press("Не спать")
        #expect(scene.sleep.mode == .asUsual)
        #expect(try bench.element("Не спать").value == "спит сам")
    }

    @Test func `the two sleep keys are never lit together`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Не спать")
        try await bench.press("Не спать с закрытой крышкой")
        await scene.sleep.settled()
        await bench.settle()
        #expect(scene.sleep.mode == .awakeLidClosed)
        #expect(try !bench.element("Не спать").isSelected)
        #expect(try bench.element("Не спать").value == "уже не спит")
        #expect(try bench.element("Не спать с закрытой крышкой").isSelected)
        try await bench.press("Не спать с закрытой крышкой")
        #expect(scene.sleep.mode == .asUsual)
    }

    @Test func `a key says until when`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        scene.sleep.choose(.awake)
        scene.sleep.choose(limit: .app(AppReference(bundleID: "com.google.Chrome", name: "Google Chrome")))
        await bench.settle()
        #expect(try bench.element("Не спать").value == "с Chrome")
        scene.sleep.choose(limit: .date(scene.clock.now + 3600))
        await bench.settle()
        #expect(try bench.element("Не спать").value.hasPrefix("до "))
    }

    @Test func `the password is explained before it is asked for`() async throws {
        scene.power.canDisableSleep = false
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Не спать с закрытой крышкой")
        #expect(scene.power.permissionRequests == 0)
        #expect(bench.words.contains { $0.contains("Пароль нужен один раз") })
        try await bench.press("Ввести пароль…")
        await scene.sleep.settled()
        await bench.settle()
        #expect(scene.power.permissionRequests == 1)
        #expect(scene.sleep.mode == .awakeLidClosed)
        #expect(!bench.words.contains("Ввести пароль…"))
    }

    @Test func `the password can be declined`() async throws {
        scene.power.canDisableSleep = false
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Не спать с закрытой крышкой")
        try await bench.press("Не надо")
        #expect(scene.sleep.problem == nil)
        #expect(try bench.element("Не спать с закрытой крышкой").value == "уснёт")
    }

    @Test func `sleep switched off elsewhere can be given back from the panel`() async throws {
        scene.power.isSleepDisabled = true
        scene.sleep.refresh()
        let bench = Bench(PanelView(model: scene.model))
        #expect(try bench.element("Не спать с закрытой крышкой").value == "кто-то включил")
        try await bench.press("Не спать с закрытой крышкой")
        await scene.sleep.settled()
        await bench.settle()
        #expect(!scene.power.isSleepDisabled)
        #expect(try bench.element("Не спать с закрытой крышкой").value == "уснёт")
    }

    @Test func `a time chosen on a key belongs to this key`() async {
        let hour = SleepLimit.date(scene.clock.now + 3600)
        QuickKeys.start(.awakeLidClosed, hour, scene.sleep)
        await scene.sleep.settled()
        #expect(scene.sleep.mode == .awakeLidClosed)
        #expect(scene.sleep.limit == hour)
        // The arrow of the other key moves the session there.
        QuickKeys.start(.awake, hour, scene.sleep)
        await scene.sleep.settled()
        #expect(scene.sleep.mode == .awake)
        #expect(scene.sleep.limit == hour)
    }

    @Test func `a time chosen for the lid without the permission does not start the other mode`() {
        scene.power.canDisableSleep = false
        QuickKeys.start(.awakeLidClosed, .date(scene.clock.now + 3600), scene.sleep)
        #expect(scene.sleep.mode == .asUsual)
        #expect(scene.sleep.problem == .needsPermission)
    }

    @Test func `the panel asks for more room when a question appears, and gives it back`() async throws {
        scene.power.canDisableSleep = false
        var heights: [CGFloat] = []
        var bench: Bench!
        bench = Bench(PanelView(model: scene.model, onResize: { heights.append(bench?.idealHeight ?? 0) }))
        let before = bench.idealHeight
        try await bench.press("Не спать с закрытой крышкой")
        #expect(bench.idealHeight > before + 30)
        #expect(!heights.isEmpty)
        let count = heights.count
        try await bench.press("Не надо")
        #expect(bench.idealHeight == before)
        #expect(heights.count > count)
    }

    @Test func `a Mac without a lid has no key for it`() {
        scene.power.hasLid = false
        let bench = Bench(PanelView(model: scene.model))
        #expect(bench.words.contains("Не спать"))
        #expect(!bench.words.contains("Не спать с закрытой крышкой"))
    }

    @Test func `every key has its details behind an arrow of its own`() {
        let words = Bench(PanelView(model: scene.model)).words
        #expect(["Не спать", "С крышкой", "Микрофон", "Разогрев"].allSatisfy { words.contains("Подробнее: \($0)") })
    }
}

@Suite(.serialized) struct WarmUpPanelTests {
    let scene = StandInScene()

    @Test func `a frozen app is named on the key and wakes up at one press`() async throws {
        scene.frozen.freeze("com.figma.Desktop")
        scene.warmUp.refresh()
        let bench = Bench(PanelView(model: scene.model))
        #expect(try bench.element("Разбудить замёрзшие программы").value == "замёрз Figma")
        try await bench.press("Разбудить замёрзшие программы")
        await scene.warmUp.settled()
        await bench.settle()
        #expect(scene.frozen.woken.map(\.name) == ["Figma"])
        #expect(try bench.element("Разбудить замёрзшие программы").value == "разбудил Figma")
    }

    @Test func `with nobody frozen the key says so and disturbs nobody`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        #expect(try bench.element("Разбудить замёрзшие программы").value == "все живы")
        try await bench.press("Разбудить замёрзшие программы")
        #expect(scene.frozen.woken.isEmpty)
        #expect(try bench.element("Разбудить замёрзшие программы").value == "никто не замёрз")
    }
}

@Suite(.serialized) struct VitalsPanelTests {
    let scene = StandInScene()

    @Test func `the load is on the panel in numbers too`() throws {
        let words = Bench(PanelView(model: scene.model)).words
        let latest = try #require(scene.monitor.latest)
        #expect(words.contains("cpu \(latest.processor.percent)"))
        #expect(words.contains("mem \(latest.memory.used.memoryWords)"))
        #expect(words.contains("Температура 54 градусов"))
        #expect(words.contains { $0.hasPrefix("net, приходит, ") })
    }

    @Test func `before the first look the graphs are empty and nothing is made up`() {
        let words = Bench(PanelView(model: StandInScene(filled: false).model)).words
        #expect(words.contains("cpu "))
        #expect(!words.contains { $0.hasPrefix("cpu ") && $0.hasSuffix("%") })
    }

    @Test func `the line at the bottom leads to the pages behind it`() async throws {
        var pages: [Page?] = []
        scene.model.actions.openPage = { pages.append($0) }
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("80 %, 87 циклов, ёмкость 90 %")
        try await bench.press("свободно 81,4 ГБ")
        try await bench.press("окно")
        #expect(pages == [.battery, .programs, nil])
    }
}

@Suite(.serialized) struct SoundPanelTests {
    let scene = StandInScene()

    func volume(_ id: String) -> Double? { scene.mixer.channels.first { $0.id == id }?.volume }

    @Test func `the level follows the hand`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        let fader = try bench.element("Google Chrome").frame
        await bench.drag(from: CGPoint(x: fader.midX, y: fader.minY + 2), to: CGPoint(x: fader.midX, y: fader.midY))
        #expect(abs(try #require(volume("com.google.Chrome")) - 0.5) < 0.02)
        #expect(scene.sound.gains["com.google.Chrome"] != nil)
    }

    @Test func `a click on the column sets the level there`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        let fader = try bench.element("Google Chrome").frame
        await bench.click(CGPoint(x: fader.midX, y: fader.minY + fader.height * 0.75))
        #expect(abs(try #require(volume("com.google.Chrome")) - 0.25) < 0.02)
    }

    @Test func `the fader stops at the ends of its column`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        let fader = try bench.element("Google Chrome").frame
        await bench.drag(from: CGPoint(x: fader.midX, y: fader.minY + 8), to: CGPoint(x: fader.midX, y: fader.maxY + 300))
        #expect(volume("com.google.Chrome") == 0)
        await bench.drag(from: CGPoint(x: fader.midX, y: fader.midY), to: CGPoint(x: fader.midX, y: fader.minY - 300))
        #expect(volume("com.google.Chrome") == 1)
    }

    @Test func `in the window the taller faders keep the same scale`() async throws {
        let navigation = Navigation()
        let bench = Bench(MainView(model: scene.model, settings: SettingsActions(), navigation: navigation).frame(width: MainView.size.width, height: MainView.size.height))
        await bench.settle()
        let fader = try bench.element("Google Chrome").frame
        #expect(fader.height > 150)
        await bench.click(CGPoint(x: fader.midX, y: fader.midY))
        #expect(abs(try #require(volume("com.google.Chrome")) - 0.5) < 0.02)
    }

    @Test(.enabled(if: Keyboard.isFree, "somebody is typing in this account"))
    func `a fader is framed for the keyboard, and not for the mouse`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        await bench.takeKeyboard()
        let fader = try bench.element("Google Chrome").frame
        let middle = CGPoint(x: fader.midX, y: fader.midY)
        // The frame runs two points outside of the column.
        let edge = CGPoint(x: fader.minX - 2, y: fader.midY)
        await bench.click(middle)
        let bare = try #require(bench.color(at: edge))
        await bench.press(key: 126, "\u{F700}")
        #expect(abs(try #require(volume("com.google.Chrome")) - 0.55) < 0.011)
        #expect(bench.color(at: edge) != bare)
        await bench.click(middle)
        #expect(bench.color(at: edge) == bare)
    }

    @Test func `the icon mutes the app and brings it back`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Заглушить Spotify")
        #expect(scene.sound.gains["com.spotify.client"] == 0)
        #expect(try bench.element("Заглушить Spotify").value == "заглушен")
        try await bench.press("Заглушить Spotify")
        #expect(scene.sound.gains["com.spotify.client"] == Mixer.gain(0.35))
    }

    @Test func `VoiceOver meets an ordinary slider`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        #expect(try bench.element("Spotify").role == "AXSlider")
        #expect(try bench.element("Spotify").value == "0.35")
        try await bench.increment("Spotify")
        #expect(abs(try #require(volume("com.spotify.client")) - 0.4) < 0.011)
    }

    @Test func `the first touch of a fader explains the permission macOS will ask for`() async throws {
        scene.sound.capturePermission = .notAsked
        let bench = Bench(PanelView(model: scene.model))
        scene.mixer.refresh()
        let fader = try bench.element("Google Chrome").frame
        await bench.click(CGPoint(x: fader.midX, y: fader.midY))
        #expect(volume("com.google.Chrome") == 1)
        #expect(bench.words.contains { $0.contains("Ничего не сохраняется") })
        try await bench.press("Разрешить")
        await bench.settle(0.1)
        #expect(scene.mixer.permission == .granted)
        #expect(bench.words.contains("Google Chrome"))
    }

    @Test func `after a refusal the button leads to System Settings instead of doing nothing`() async throws {
        var isOpened = false
        scene.model.actions.openSoundAccess = { isOpened = true }
        scene.sound.capturePermission = .denied
        scene.mixer.refresh()
        scene.mixer.toggleMute("com.google.Chrome")
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Открыть Настройки")
        #expect(isOpened)
    }

    @Test func `silence is explained`() {
        let quiet = StandInScene(apps: [], settings: [:])
        let bench = Bench(PanelView(model: quiet.model))
        #expect(bench.words.contains("Пока тихо"))
    }

    @Test func `on a monitor with its own knob the common fader is out of use`() throws {
        scene.sound.outputVolume = nil
        scene.mixer.refresh()
        let bench = Bench(PanelView(model: scene.model))
        #expect(try !bench.element("Общая громкость").isEnabled)
    }

    @Test func `with more apps than there is room for, the panel keeps its size`() {
        let many = StandInScene(apps: (1...12).map { SoundingApp(id: "app\($0)", name: "Программа \($0)", isPlaying: true) }, settings: [:])
        #expect(Bench(PanelView(model: many.model)).window.frame.size == Bench(PanelView(model: scene.model)).window.frame.size)
    }
}

@Suite(.serialized) struct MicrophonePanelTests {
    let scene = StandInScene()

    @Test func `the key mutes and says so`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Микрофон включён")
        #expect(scene.microphones.muted.count == 2)
        #expect(try bench.element("Микрофон выключен").value == "выключен")
        try await bench.press("Микрофон выключен")
        #expect(scene.microphones.muted.isEmpty)
    }

    @Test func `a leak is named on the key`() async throws {
        scene.microphones.stubborn = [StandInScene.studioMicrophone.id]
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Микрофон включён")
        #expect(try bench.element("Выключен, но Google Chrome слышит").value == "но слышит Chrome")
    }

    @Test func `a key that did not work does not look as if it had`() async throws {
        scene.microphones.disobedient = [StandInScene.studioMicrophone.id]
        scene.microphones.listeners = []
        scene.microphones.onChange()
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Микрофон включён")
        #expect(try bench.element("Микрофон не выключился").value == "не выключился")
        #expect(!bench.words.contains("Микрофон выключен"))
    }

    @Test func `an argument over the microphone is mentioned on the key`() throws {
        scene.microphones.listeners = []
        for _ in 0..<10 { scene.microphones.connect(StandInScene.airPods); scene.microphones.disconnect(StandInScene.airPods.id, fallingBackTo: StandInScene.builtInMicrophone.id) }
        let bench = Bench(PanelView(model: scene.model))
        #expect(try bench.element("Микрофон включён").value == "кто-то его меняет")
    }

    @Test func `without a microphone the key is out of use`() throws {
        scene.microphones.microphones = []
        scene.microphones.onChange()
        #expect(try !Bench(PanelView(model: scene.model)).element("Микрофона нет").isEnabled)
    }
}

@Suite(.serialized) struct TapePanelTests {
    let scene = StandInScene()

    @Test func `a click on a copy puts it back on the pasteboard and confirms it`() async throws {
        var copied: [String] = []
        scene.model.actions.copy = { copied.append($0.text) }
        let bench = Bench(PanelView(model: scene.model))
        try await bench.press("Цвет #3B5B92")
        #expect(copied == ["#3B5B92"])
        #expect(try bench.element("Цвет #3B5B92").value == "В буфере")
        // And with a real click, on a card that can also be dragged.
        await bench.click(try bench.element("swift test --filter SleepKeeper").center)
        #expect(copied == ["#3B5B92", "swift test --filter SleepKeeper"])
    }

    @Test func `with remembering switched off the panel does not invite to copy`() {
        let empty = StandInScene(filled: false)
        empty.history.intake = .paused
        #expect(Bench(PanelView(model: empty.model)).words.contains("Запоминание выключено в настройках."))
    }

    @Test func `a new shortcut is on the panel at once`() async throws {
        let bench = Bench(PanelView(model: scene.model))
        scene.model.preferences.assign(Shortcut(keyCode: 9, modifiers: [.option, .command]), to: .history)
        await bench.settle()
        #expect(bench.words.contains("вся история, ⌥ ⌘ V"))
    }

    @Test func `the last five copies are shown, the newest first`() {
        let bench = Bench(PanelView(model: scene.model))
        let cards = scene.history.clips.map(\.spoken)
        #expect(bench.words.filter(cards.contains) == Array(cards.prefix(5)))
    }

    @Test func `every tool does its own job`() async throws {
        var calls: [String] = []
        scene.model.actions.copyScreenText = { calls.append("text") }
        scene.model.actions.pickColor = { calls.append("color") }
        scene.model.actions.stripFormatting = { calls.append("plain") }
        scene.model.actions.fixLayout = { calls.append("layout") }
        scene.model.actions.openHistory = { calls.append("history") }
        let bench = Bench(PanelView(model: scene.model))
        for name in ["Текст с экрана", "Цвет с экрана", "Убрать оформление", "Исправить раскладку", "вся история, ⌃ ⌘ V"] { try await bench.press(name) }
        #expect(calls == ["text", "color", "plain", "layout", "history"])
    }

    @Test func `an empty history invites to copy something`() {
        let bench = Bench(PanelView(model: StandInScene(filled: false).model))
        #expect(bench.words.contains("Скопируй что-нибудь, и оно останется здесь."))
    }

    @Test func `when macOS hides the copies, the panel says so and shows the way`() async throws {
        var isOpened = false
        scene.model.actions.openClipboardAccess = { isOpened = true }
        scene.history.intake = .blocked
        let bench = Bench(PanelView(model: scene.model))
        #expect(bench.words.contains { $0.hasPrefix("macOS не показывает Ricasso") })
        try await bench.press("Открыть Настройки")
        #expect(isOpened)
    }

    @Test func `the question about opening at login is asked once and takes both answers`() async throws {
        for (button, expected) in [("Открывать", true), ("Не надо", false)] {
            var answers: [Bool] = []
            let model = scene.model(invitation: LoginInvitation(isOpen: true, answer: { answers.append($0) }))
            let bench = Bench(PanelView(model: model))
            try await bench.press(button)
            #expect(answers == [expected])
            #expect(!bench.words.contains { $0.hasPrefix("Открывать Ricasso при входе") })
        }
    }

    @Test func `a new version is offered on the panel, and one press installs it`() async throws {
        let system = StandInUpdates(waiting: "0.3.1")
        let updates = Updates(system: system)
        let bench = Bench(PanelView(model: scene.model(updates: updates)))
        #expect(bench.words.contains { $0.hasPrefix("Вышел Ricasso 0.3.1") })
        try await bench.press("Обновить")
        #expect(system.installed == [Version("0.3.1")])
    }

    /// The question about the login may wait there for weeks.
    @Test func `a new version comes before the question about opening at login`() async throws {
        let model = scene.model(invitation: LoginInvitation(isOpen: true), updates: Updates(system: StandInUpdates(waiting: "0.3.1")))
        let bench = Bench(PanelView(model: model))
        #expect(bench.words.contains { $0.hasPrefix("Вышел Ricasso 0.3.1") })
        try await bench.press("Потом")
        #expect(bench.words.contains { $0.hasPrefix("Открывать Ricasso при входе") })
    }

    @Test func `put off, the new version is not mentioned again`() async throws {
        let system = StandInUpdates(waiting: "0.3.1")
        let bench = Bench(PanelView(model: scene.model(updates: Updates(system: system))))
        try await bench.press("Потом")
        #expect(!bench.words.contains { $0.contains("0.3.1") })
        #expect(system.installed.isEmpty)
    }

    @Test func `whoever keeps the Mac awake is told that the update does not change that`() async throws {
        scene.sleep.choose(.awake)
        let bench = Bench(PanelView(model: scene.model(updates: Updates(system: StandInUpdates(waiting: "0.3.1")))))
        #expect(bench.words.contains { $0.contains("0.3.1") && $0.contains("Mac не уснёт") })
    }

    /// Restarting gives a muted microphone back.
    @Test func `with a muted microphone the panel does not talk about a new version`() async throws {
        let updates = Updates(system: StandInUpdates(waiting: "0.3.1"))
        updates.hold = { [microphone = scene.microphone] in microphone.isMuted ? .microphone : nil }
        scene.microphone.toggleMute()
        let bench = Bench(PanelView(model: scene.model(updates: updates)))
        #expect(!bench.words.contains { $0.contains("0.3.1") })
        scene.microphone.toggleMute()
        await bench.settle()
        #expect(bench.words.contains { $0.contains("0.3.1") })
    }
}
