import AppKit
import RicassoCore
import RicassoStandIns
@testable import RicassoUI
import SwiftUI
import Testing

@Suite(.serialized) struct WindowTests {
    let scene = StandInScene()
    let navigation = Navigation()

    func bench(_ page: Page = .overview, _ settings: SettingsActions = SettingsActions()) async -> Bench {
        navigation.page = page
        let bench = Bench(MainView(model: scene.model, settings: settings, navigation: navigation).frame(width: MainView.size.width, height: MainView.size.height))
        await bench.settle(0.1)
        return bench
    }

    @Test func `the sidebar opens every page`() async throws {
        let bench = await bench()
        for (page, sign) in [(Page.load, "кто занимает"), (.battery, "история"), (.programs, "что уйдёт"), (.settings, "Разрешения macOS"), (.overview, "буфер")] {
            try await bench.press(page.title)
            await bench.settle(0.1)
            #expect(navigation.page == page)
            #expect(try bench.element(page.title).isSelected)
            #expect(bench.words.contains(sign), "\(page)")
        }
    }

    @Test func `the first page has everything the panel has`() async {
        let panel = Bench(PanelView(model: scene.model)).elements.filter { $0.role == "AXButton" || $0.role == "AXSlider" }.map(\.label)
        let page = await bench().words
        // The line at the bottom turns into two tiles. And in our own window there is no text of somebody else's to correct.
        #expect(panel.filter { !page.contains($0) } == ["Исправить раскладку", "80 %, 87 циклов, ёмкость 90 %", "окно", "Настройки и выход"])
        #expect(page.contains("Батарея") && page.contains("Диск"))
    }

    @Test(arguments: Page.allCases) func `in the smallest window nothing is cut off`(page: Page) async {
        await scene.programs.load()
        await scene.programs.select(scene.disk.apps[1])
        navigation.page = page
        let size = MainView.smallest
        let bench = Bench(MainView(model: scene.model, settings: SettingsActions(), navigation: navigation).frame(width: size.width, height: size.height))
        await bench.settle(0.15)
        #expect(bench.window.frame.size == size)
        let outside = bench.elements.filter { $0.frame.width > 0 && !CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -1).contains($0.frame) }
        #expect(outside.isEmpty, "\(outside.map { "\($0.role) \($0.label) \($0.frame)" })")
    }

    // MARK: Load

    @Test func `the hungriest apps are listed by memory or by processor`() async throws {
        let bench = await bench(.load)
        let names = bench.words.filter { ($0.hasSuffix(" ГБ") || $0.hasSuffix(" МБ")) && $0.contains(", ") && $0.first?.isLetter == true }.map { String($0.prefix { $0 != "," }) }
        #expect(Array(names.prefix(3)) == ["Google Chrome", "Xcode", "Figma"])
        #expect(bench.words.contains { $0.hasPrefix("Google Chrome, другая учётка, ") })
        #expect(bench.words.contains { $0.hasPrefix("WindowServer, macOS, ") })
        await scene.consumers.look()
        // The tile above has the same name, the choice is a button.
        try #require(bench.elements.first { $0.role == "AXButton" && $0.label == "процессор" }).node.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
        await bench.settle()
        #expect(scene.consumers.order == .processor)
        #expect(bench.words.contains { $0.hasPrefix("Google Chrome, ") && $0.hasSuffix(" %") })
        // The graph shows 50 percent, the apps of the list explain only a part of it.
        #expect(bench.words.contains { $0.hasPrefix("ядро и мелкие процессы, macOS, ") })
    }

    @Test func `a window nobody sees does not go through all processes`() async {
        scene.monitor.isWatched = false
        _ = await bench(.load)
        #expect(scene.consumers.all.isEmpty)
        scene.monitor.isWatched = true
        _ = await bench(.load)
        #expect(!scene.consumers.all.isEmpty)
    }

    @Test func `a frozen app can be woken up alone`() async throws {
        scene.frozen.freeze("com.figma.Desktop")
        scene.frozen.freeze("ru.keepcoder.Telegram")
        let bench = await bench(.load)
        try await bench.press("Разбудить Figma")
        await scene.warmUp.settled()
        await bench.settle()
        #expect(scene.frozen.woken.map(\.name) == ["Figma"])
        #expect(!bench.words.contains("Разбудить Figma"))
        try await bench.press("Разбудить всех")
        await scene.warmUp.settled()
        #expect(scene.frozen.woken.map(\.name) == ["Figma", "Telegram"])
    }

    @Test func `short memory is said in words, not only in color`() async {
        scene.vitals.pressure = .critical
        scene.monitor.look()
        #expect(await bench(.load).words.contains("не хватает"))
    }

    // MARK: Battery

    @Test func `the battery tells its charge, its health and its cycles`() async {
        let words = await bench(.battery).words
        for expected in ["4421 из 5635 мА·ч", "5635 из 6249 мА·ч", "macOS считает: 95 %", "температура: 30,6°", "зарядка: 100 Вт, 20 В", "весь Mac: 21,4 Вт", "батарея: отдыхает"] {
            #expect(words.contains(expected), "\(expected)")
        }
        #expect(words.contains("Первая запись сделана"))
    }

    @Test func `the diary of the battery is drawn from its second day on`() async {
        let log = BatteryLog(entries: [.init(date: .now - 86_400 * 90, fullCharge: 6000, designCharge: 6249, cycles: 3)])
        let old = StandInScene(batteryLog: log)
        navigation.page = .battery
        let bench = Bench(MainView(model: old.model, settings: SettingsActions(), navigation: navigation).frame(width: 960, height: 620))
        await bench.settle(0.1)
        #expect(bench.words.contains("Ёмкость по дням: была 96 %, теперь 90 %"))
    }

    // MARK: Settings

    @Test func `the settings tell the version, look for a new one and install it`() async throws {
        let system = StandInUpdates()
        var actions = SettingsActions()
        actions.version = "0.3.0"
        actions.updates = Updates(system: system)
        let bench = await bench(.settings, actions)
        #expect(bench.words.contains { $0.contains("Версия 0.3.0") })
        // No network.
        try await bench.press("Проверить")
        #expect(bench.words.contains { $0.contains("GitHub не ответил") })
        system.out = Version("0.3.0")
        try await bench.press("Проверить")
        #expect(bench.words.contains { $0.contains("Новее нет") })
        system.out = Version("0.3.1")
        try await bench.press("Проверить")
        try await bench.press("Обновить до 0.3.1")
        #expect(system.installed == [Version("0.3.1")])
    }

    @Test func `an update that has to wait says for what`() async throws {
        let updates = Updates(system: StandInUpdates(waiting: "0.3.1"))
        var held: Updates.Hold? = .microphone
        updates.hold = { held }
        var actions = SettingsActions()
        actions.updates = updates
        #expect(await bench(.settings, actions).words.contains { $0.contains("когда включишь микрофон") })
        held = .sleep
        #expect(await bench(.settings, actions).words.contains { $0.contains("когда Mac снова можно будет уснуть") })
    }

    @Test func `where the app cannot replace itself, there is a way to the site and no switch`() async throws {
        let system = StandInUpdates(out: "0.3.1")
        system.canReplaceItself = false
        var actions = SettingsActions()
        actions.updates = Updates(system: system)
        var visits = 0
        actions.openSite = { visits += 1 }
        let bench = await bench(.settings, actions)
        #expect(!bench.words.contains("Обновляться самому"))
        try await bench.press("Проверить")
        try await bench.press("Скачать 0.3.1")
        #expect(visits == 1)
    }

    @Test func `the way the app opens can be chosen`() async throws {
        let bench = await bench(.settings)
        #expect(bench.words.contains("Панель под значком"))
        scene.model.preferences.values.opening = .window
        await bench.settle(0.1)
        #expect(bench.words.contains("Окно со всеми разделами"))
    }

    @Test func `a missing permission has a button, a given one does not`() async throws {
        var opened: [String] = []
        var actions = SettingsActions()
        actions.permissions = {
            [PermissionState(id: "a", title: "Полный доступ к диску", reason: "Удаление программ", isGiven: false, open: { opened.append("a") }),
             PermissionState(id: "b", title: "Запись экрана", reason: "Текст с экрана", isGiven: true, open: { opened.append("b") })]
        }
        let bench = await bench(.settings, actions)
        #expect(bench.words.filter { $0.hasPrefix("Открыть Настройки") } == ["Открыть Настройки: Полный доступ к диску"])
        try await bench.press("Открыть Настройки: Полный доступ к диску")
        #expect(opened == ["a"])
    }

    @Test func `every tab of the settings opens`() async throws {
        let bench = await bench(.settings)
        for (tab, sign) in [("Клавиши", "История буфера"), ("Сон", "Работа с закрытой крышкой"), ("Буфер", "Очистить историю…"), ("Общие", "Версия")] {
            try await bench.press(tab)
            await bench.settle(0.1)
            #expect(bench.words.contains { $0.hasPrefix(sign) }, "\(tab)")
        }
    }
}

@Suite(.serialized) struct ProgramsPageTests {
    let scene = StandInScene()

    func bench() async -> Bench {
        await scene.programs.load()
        let bench = Bench(ProgramsPage(programs: scene.programs, monitor: scene.monitor, actions: scene.model.actions).frame(width: 750, height: 580))
        await scene.programs.measured()
        await bench.settle(0.1)
        return bench
    }

    @Test func `a chosen app shows everything it would take along`() async throws {
        let bench = await bench()
        try await bench.press("Sketch")
        await bench.settle(0.15)
        #expect(try bench.element("Sketch.app").value == "выбрано")
        #expect(try bench.element("com.bohemiancoding.sketch3.plist").value == "выбрано")
        // Only a resemblance: that is for the person to decide.
        #expect(try bench.element("Sketch Mirror").value == "не выбрано")
        #expect(bench.words.contains("В Корзину, 1,8 ГБ"))
    }

    @Test func `a line can be left out, and the button counts again`() async throws {
        let bench = await bench()
        try await bench.press("Sketch")
        await bench.settle(0.15)
        try await bench.press("com.bohemiancoding.sketch3")
        #expect(bench.words.contains { $0.hasPrefix("В Корзину, 6") })
        try await bench.press("В Корзину, 606 МБ")
        await bench.settle(0.1)
        #expect(!scene.disk.trashed.contains { $0.hasSuffix("Application Support/com.bohemiancoding.sketch3") })
        #expect(scene.disk.trashed.contains("/Applications/Sketch.app"))
    }

    @Test func `what went to the Trash can be brought back with one press`() async throws {
        let bench = await bench()
        try await bench.press("Sketch")
        await bench.settle(0.15)
        try await bench.press("В Корзину, 1,8 ГБ")
        await bench.settle(0.1)
        #expect(bench.words.contains { $0.hasPrefix("В Корзине 6 объектов, 1,8 ГБ.") })
        #expect(!bench.elements.contains { $0.role == "AXButton" && $0.label == "Sketch" && $0.value == "184 МБ" })
        try await bench.press("Вернуть")
        await bench.settle(0.15)
        #expect(scene.disk.trashed.isEmpty)
        #expect(bench.elements.contains { $0.role == "AXButton" && $0.label == "Sketch" && $0.value == "184 МБ" })
    }

    @Test func `an app that is open says that it will be closed first`() async throws {
        scene.disk.running = ["/Applications/Figma.app"]
        let bench = await bench()
        try await bench.press("Figma")
        await bench.settle(0.15)
        #expect(bench.words.contains { $0.hasPrefix("Закрыть и в Корзину, ") })
    }

    @Test func `a part of macOS is not offered for removal`() async throws {
        let bench = await bench()
        try await bench.press("Safari")
        await bench.settle(0.15)
        #expect(bench.words.contains("Это часть macOS, убрать её нельзя."))
        #expect(try !bench.element("В Корзину").isEnabled)
    }

    @Test func `leftovers and caches are never chosen in advance`() async throws {
        let bench = await bench()
        try await bench.press("Хвосты")
        await bench.settle(0.15)
        #expect(try bench.element("com.colliderli.iina").value == "не выбрано")
        try await bench.press("Кэш")
        await bench.settle(0.15)
        #expect(try bench.element("Сборки Xcode").value == "не выбрано")
        // Two kilobytes are not worth a line.
        #expect(!bench.words.contains("tiny"))
        #expect(try !bench.element("В Корзину").isEnabled)
    }

    @Test func `without full access to the disk the page says what is missing`() async throws {
        var isOpened = false
        scene.model.actions.openDiskAccess = { isOpened = true }
        scene.disk.seesEverything = false
        let bench = await bench()
        #expect(bench.words.contains { $0.hasPrefix("Без полного доступа к диску") })
        try await bench.press("Открыть Настройки")
        #expect(isOpened)
    }

    @Test func `the search narrows the list`() async {
        let bench = await bench()
        scene.programs.query = "tele"
        await bench.settle()
        #expect(bench.words.contains("Telegram"))
        #expect(!bench.words.contains("Figma"))
        scene.programs.query = "ничего такого"
        await bench.settle()
        #expect(bench.words.contains("Ничего не нашлось"))
    }
}
