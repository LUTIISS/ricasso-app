import AppKit
import Observation
import RicassoCore
import RicassoSystem
import RicassoUI
import ServiceManagement

/// Puts everything together: the rules from RicassoCore, macOS from RicassoSystem, the windows from RicassoUI.
final class Desk {
    private let preferences: Preferences
    private let consent = AdministratorConsent()
    private let power: SystemPower
    private let sleep: SleepKeeper
    private let mixer: Mixer
    private let microphone: MicrophoneKeeper
    private let store: ClipFolder?
    private let history: ClipHistory
    private let thumbnails: ClipThumbnails
    private let apps: RunningApps
    private let invitation: LoginInvitation
    private let watcher: PasteboardWatcher
    private let editor: SelectionEditor
    private let monitor: Monitor
    private let gauges: Gauges
    private let warmUp: WarmUp
    private let consumers: Consumers
    private let programs = Programs(system: ProgramsOnDisk())
    private let notices = NoticeWindow()
    private let updates: Updates?

    private var hotkeys: Hotkeys!
    private var statusItem: StatusItem!
    private var panel: PanelWindow!
    private var historyWindow: HistoryWindow!
    private var window: MainWindow!
    private var watchers: [Any] = []
    private var following: [Task<Void, Never>] = []
    private var hasAskedToType = false
    private var hotkeyTroubles: [Command: String] = [:]

    /// The main menu is made outside of here.
    var onLanguage: () -> Void = {}

    private static let greetedKey = "hasShownPanelOnce"
    private static let lookedForUpdateKey = "lookedForUpdate"
    private static let lastVersionKey = "lastVersion"
    private static let sessionKey = "sleepSession"

    init() {
        preferences = Preferences()
        let values = preferences.values
        Language.current = values.language.language
        let power = SystemPower(consent: consent)
        self.power = power
        sleep = SleepKeeper(power: power, scheduler: MainScheduler(), keepsDisplayOn: values.keepsDisplayOn, batteryFloor: values.batteryFloor)
        mixer = Mixer(system: SystemSound(), settings: values.volumes, save: { [preferences] in preferences.values.volumes = $0 })
        microphone = MicrophoneKeeper(
            system: SystemMicrophones(isLidClosed: { power.isLidClosed }), memory: values.microphone,
            save: { [preferences] in preferences.values.microphone = $0 }
        )

        let folder = URL.applicationSupportDirectory.appending(path: "Ricasso/Clipboard", directoryHint: .isDirectory)
        var store: ClipFolder?
        do { store = try ClipFolder(folder: folder) } catch { Journal.trouble("no folder for clips: \(error)") }
        self.store = store
        // Without the folder the history works until the app quits, which beats not working at all.
        history = ClipHistory(store: store ?? MemoryClips(), countLimit: values.clipCount, ageLimit: values.clipAge.seconds)
        thumbnails = ClipThumbnails(history: history)
        let frontApps = FrontApps()
        watcher = PasteboardWatcher(recentApps: { frontApps.recent }) { [history] in history.add($0, source: $1) }
        editor = SelectionEditor(watcher: watcher)
        apps = RunningApps(find: Self.findRunningApps)
        invitation = LoginInvitation(isOpen: Self.shouldInvite) { accepted in
            UserDefaults.standard.set(true, forKey: Self.invitedKey)
            if accepted { Self.setOpensAtLogin(true) }
        }

        let sensors = Sensors()
        monitor = Monitor(source: SystemVitals(sensors: sensors))
        let log = JSONFile<BatteryLog.Entry>(.applicationSupportDirectory.appending(path: "Ricasso/battery.json"))
        gauges = Gauges(
            battery: { BatteryGauge.read(sensors: sensors) }, verdict: BatteryGauge.readVerdict,
            disk: { answer in Task { answer(await Task.detached(priority: .userInitiated, operation: SystemVitals.startupDisk).value) } },
            log: BatteryLog(entries: log.load(), save: log.save)
        )
        warmUp = WarmUp(find: FrozenApps.find, wake: FrozenApps.wake)
        updates = SelfUpdate().map { update in
            Updates(
                system: update, isOn: values.updatesItself, lastLook: UserDefaults.standard.object(forKey: Self.lookedForUpdateKey) as? Date,
                save: { UserDefaults.standard.set($0, forKey: Self.lookedForUpdateKey) }
            )
        }
        consumers = Consumers(me: getuid(), cores: ProcessInfo.processInfo.activeProcessorCount, read: ProcessList.loadedRows)

        makeWindows()
        hotkeys = Hotkeys { [weak self] in self?.perform($0) }
        for (command, shortcut) in values.shortcuts { register(shortcut, for: command) }
        history.layout = InputSources.pairedLayout() ?? .standard
        follow()
        if values.remembersCopies { watcher.start() }
        goOnKeepingAwake()
        tellAboutUpdate()
        // Nothing else tells a new user where the app lives: it has no window and no Dock icon.
        if !UserDefaults.standard.bool(forKey: Self.greetedKey) {
            UserDefaults.standard.set(true, forKey: Self.greetedKey)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.show() }
        }
        Journal.note("""
            started: lid \(power.hasLid), sleep disabled \(power.isSleepDisabled), lid consent \(consent.isGiven), \
            sound capture \(mixer.permission), typing \(Typist.isAllowed), screen \(ScreenText.isAllowed), pasteboard \(watcher.access) (\(NSPasteboard.general.accessBehavior.rawValue)), \
            outputs \(mixer.outputs.count), microphones \(microphone.microphones.count), clips \(history.clips.count)
            """)
    }

    // MARK: Windows

    private func makeWindows() {
        var actions = AppActions()
        actions.copy = { [weak self] in self?.copy($0) }
        actions.dragProvider = { [history] in ClipDrag.provider(for: $0, contents: history.contents(of: $0.id)) }
        actions.openHistory = { [weak self] in self?.perform(.history) }
        actions.copyScreenText = { [weak self] in self?.perform(.screenText) }
        actions.pickColor = { [weak self] in self?.perform(.color) }
        actions.stripFormatting = { [weak self] in self?.stripFormatting() }
        actions.fixLayout = { [weak self] in self?.perform(.fixLayout) }
        actions.openClipboardAccess = { Self.openPrivacy("Privacy_Pasteboard") }
        actions.openSoundAccess = { Self.openPrivacy("Privacy_ScreenCapture") }
        actions.openDiskAccess = { Self.openPrivacy("Privacy_AllFiles") }
        actions.openTrash = { NSWorkspace.shared.open(.trashDirectory) }
        actions.showInFinder = { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: $0)]) }
        // The system dialog takes the keyboard, and the panel closes. Afterwards it comes back with the answer on it.
        actions.giveConsent = { [weak self] in
            Task {
                await self?.sleep.giveConsent()
                await self?.sleep.settled()
                self?.show()
            }
        }
        actions.allowCapture = { [weak self] in
            Task {
                await self?.mixer.allowCapture()
                self?.show()
            }
        }
        actions.openPage = { [weak self] in self?.openWindow($0) }
        actions.quit = { NSApp.terminate(nil) }
        let model = AppModel(
            sleep: sleep, mixer: mixer, microphone: microphone, history: history, thumbnails: thumbnails, monitor: monitor, gauges: gauges, warmUp: warmUp,
            consumers: consumers, programs: programs, apps: apps, invitation: invitation, updates: updates, preferences: preferences, actions: actions
        )
        statusItem = StatusItem(onClick: { [weak self] in self?.perform(.panel) }, makeMenu: { [weak self] in self?.makeMenu() ?? NSMenu() })
        panel = PanelWindow(model: model, place: { [weak self] in self?.panelPlace }, prepare: { [weak self] in self?.lookAround() }) { [weak self] isVisible in
            self?.statusItem.highlight(isVisible)
            self?.watchLoad()
        }
        window = MainWindow(model: model, settings: makeSettingsActions()) { [weak self] in self?.watchLoad() }
        historyWindow = HistoryWindow(browser: HistoryBrowser(history: history), history: history, thumbnails: thumbnails, contents: { [history] in history.contents(of: $0.id) }) { [weak self] clip, plain in
            self?.paste(clip, plain: plain)
        }
    }

    private var panelPlace: PanelWindow.Place? {
        if preferences.values.opening != .middle, let icon = statusItem.anchor ?? statusItem.likelyAnchor { return .under(icon) }
        return NSScreen.current.map { .middle($0.visibleFrame) }
    }

    /// Whatever the person has chosen as the face of the app, or the window when it is open already.
    func show() {
        guard !panel.isVisible else { return }
        if window.isOpen || preferences.values.opening == .window { openWindow() } else { panel.open() }
    }

    func openWindow(_ page: Page? = nil) {
        panel.close()
        lookAround()
        window.open(page)
    }

    private func watchLoad() {
        monitor.isWatched = panel.isVisible || window.isSeen
        // Also when it is covered: whoever waits for the sizes may do something else meanwhile.
        programs.isWatched = window.isOpen
    }

    /// The state may have changed while nobody was looking.
    private func lookAround() {
        sleep.refresh()
        mixer.look()
        microphone.refresh()
        apps.refresh()
        warmUp.refresh()
        gauges.refresh()
        updates?.lookIfDue()
        retryShortcuts()
        history.intake = intake
        history.trim()
        panel.fit()
    }

    private var intake: ClipHistory.Intake {
        if !preferences.values.remembersCopies { return .paused }
        return watcher.access == .allowed ? .open : .blocked
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(MenuAction.item(sleep.isActive ? L("Спать как обычно", "Sleep as usual") : L("Не спать", "Stay awake")) { [weak self] in self?.perform(.awake) })
        menu.addItem(MenuAction.item(microphone.isMuted ? L("Включить микрофон", "Unmute the microphone") : L("Выключить микрофон", "Mute the microphone")) { [weak self] in self?.perform(.mute) })
        menu.addItem(MenuAction.item(L("Разбудить программы", "Wake the apps")) { [weak self] in self?.perform(.warmUp) })
        menu.addItem(MenuAction.item(L("История буфера", "Clipboard history")) { [weak self] in self?.perform(.history) })
        menu.addItem(.separator())
        if let version = updates?.question {
            menu.addItem(MenuAction.item(L("Обновить до \(version)", "Update to \(version)")) { [weak self] in self?.updates?.install() })
        }
        menu.addItem(MenuAction.item(L("Открыть окно", "Open the window")) { [weak self] in self?.openWindow() })
        menu.addItem(MenuAction.item(L("Настройки…", "Settings…")) { [weak self] in self?.openWindow(.settings) })
        menu.addItem(MenuAction.item(L("Выйти из Ricasso", "Quit Ricasso")) { NSApp.terminate(nil) })
        return menu
    }

    // MARK: Following changes

    private func follow() {
        watchers = [
            BatteryWatcher { [sleep] in sleep.batteryChanged($0) },
            LidWatcher { [microphone, sleep] in
                microphone.refresh()
                sleep.refresh()
            },
            observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { [weak self] _ in
                self?.mixer.restart()
                self?.lookAround()
            },
            // Fast user switching: the microphones are shared by all accounts, the person is only in one of them.
            observe(NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidResignActiveNotification) { [microphone] _ in microphone.isAway = true },
            observe(NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] _ in
                self?.microphone.isAway = false
                self?.lookAround()
            },
            observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didLaunchApplicationNotification) { [apps] _ in apps.refresh() },
            observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didTerminateApplicationNotification) { [weak self, sleep, apps] notification in
                apps.refresh()
                // The combinations of the app that has just closed are free now.
                self?.retryShortcuts()
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if let id = app?.bundleIdentifier { sleep.appClosed(bundleID: id) }
            },
            HeatWatcher { [sleep] in sleep.heatChanged($0) },
            Self.every(Monitor.interval) { [monitor] in monitor.look() },
            // An open window goes on telling the truth when sleep is switched in Terminal or in the other account.
            Self.every(10) { [monitor, sleep] in if monitor.isWatched { sleep.refresh() } },
            // Command-H hides the panel without a word, and it would stay "open".
            observe(.default, NSApplication.didHideNotification) { [weak self] _ in
                self?.panel.close()
                self?.historyWindow.close()
            },
            // The battery ages slowly, but its diary has to be kept even when nobody opens the app.
            Self.every(1800) { [gauges, updates] in
                gauges.refresh()
                updates?.lookIfDue()
            },
        ]
        updates?.hold = { [sleep, microphone, mixer, programs] in
            if !sleep.canPause { return .sleep }
            if microphone.isMuted { return .microphone }
            if mixer.channels.contains(where: { $0.isPlaying && ($0.isMuted || $0.volume < 1) }) { return .sound }
            return programs.isWorking ? .files : nil
        }
        updates?.onInstalled = { [sleep] in
            if let session = sleep.session { UserDefaults.standard.set(try? JSONEncoder().encode(session), forKey: Self.sessionKey) }
            Successor.call()
            NSApp.terminate(nil)
        }
        // The start of a Mac is busy enough without us.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [updates] in updates?.lookIfDue() }
        let freezes = FreezeWatch(warmUp: warmUp) { [weak self] apps in
            guard self?.isSeen(on: .overview, .load) == false else { return }
            let names = apps.map(\.name).joined(separator: ", ")
            self?.notices.show(Notice(symbol: "snowflake", title: L("macOS остановила \(names)", "macOS has stopped \(names)"), detail: L("Кончилась память. Разбуди кнопкой «Разогрев», не закрывая: всё несохранённое на месте.", "Memory ran out. Wake it with Warm-up and do not close it: unsaved work is still there.")))
        }
        monitor.onLook = { freezes.memoryIs($0.memory.pressure) }
        watcher.onAccess = { [weak self] _ in self?.history.intake = self?.intake ?? .open }
        history.onLoss = { [weak self] in
            self?.notices.show(Notice(symbol: "exclamationmark.triangle.fill", title: L("Копия не сохранилась в истории", "The copy was not saved in the history"), detail: L("Не получилось записать её на диск. Проверь свободное место.", "It could not be written to the disk. Check the free space.")))
        }
        sleep.onEnding = { [weak self] _ in
            guard let self else { return }
            notices.show(Notice(symbol: "moon.fill", title: sleep.wording.title, detail: sleep.wording.detail))
        }
        following = [
            Task { [weak self, preferences] in
                for await values in Observations({ preferences.values }) { self?.apply(values) }
            },
            Task { [sleep, preferences] in
                for await keepsDisplayOn in Observations({ sleep.keepsDisplayOn }) { preferences.values.keepsDisplayOn = keepsDisplayOn }
            },
            Task { [weak self, sleep, microphone] in
                for await _ in Observations({ (sleep.isMacAwake, microphone.isMuted, sleep.wording.title, microphone.title) }) { self?.showState() }
            },
        ]
    }

    private func showState() {
        statusItem.show(isAwake: sleep.isMacAwake, isMuted: microphone.isMuted, words: "\(sleep.wording.title). \(microphone.title)")
    }

    private func apply(_ values: Preferences.Values) {
        sleep.keepsDisplayOn = values.keepsDisplayOn
        sleep.batteryFloor = values.batteryFloor
        if history.countLimit != values.clipCount { history.countLimit = values.clipCount }
        if history.ageLimit != values.clipAge.seconds { history.ageLimit = values.clipAge.seconds }
        watcher.ignoredApps = Set(values.ignoredApps.map(\.bundleID))
        if values.remembersCopies { watcher.start() } else { watcher.stop() }
        history.intake = intake
        updates?.isOn = values.updatesItself
    }

    /// Whoever keeps the Mac awake all day should not have to choose between that and an update.
    private func goOnKeepingAwake() {
        guard let left = UserDefaults.standard.data(forKey: Self.sessionKey) else { return }
        UserDefaults.standard.removeObject(forKey: Self.sessionKey)
        guard let session = try? JSONDecoder().decode(SleepSession.self, from: left) else { return }
        sleep.resume(session, isRunning: apps.isRunning)
        Journal.note("update: \(session.mode) before, \(sleep.mode) now")
    }

    /// Everything looks as before, so a new version introduces itself once.
    private func tellAboutUpdate() {
        guard let current = updates?.current else { return }
        let last = UserDefaults.standard.string(forKey: Self.lastVersionKey).flatMap(Version.init)
        UserDefaults.standard.set("\(current)", forKey: Self.lastVersionKey)
        guard let last, last < current else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.notices.show(Notice(symbol: "checkmark.circle.fill", title: L("Ricasso обновлён до \(current)", "Ricasso is now \(current)"), detail: L("Что нового, написано в настройках.", "The settings tell what is new.")))
        }
    }

    /// With some slack, so that macOS can wake up once for several things.
    private static func every(_ seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in MainActor.assumeIsolated(action) }
        timer.tolerance = seconds / 5
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (Notification) -> Void) -> Any {
        center.addObserver(forName: name, object: nil, queue: .main) { notification in
            nonisolated(unsafe) let notification = notification
            MainActor.assumeIsolated { action(notification) }
        }
    }

    // MARK: Commands

    private func perform(_ command: Command) {
        switch command {
        case .panel: if preferences.values.opening == .window { window.toggle() } else { panel.toggle() }
        case .history:
            panel.close()
            historyWindow.toggle()
        case .mute:
            microphone.toggleMute()
            guard !isSeen(on: .overview) else { return }
            notices.show(Notice(
                symbol: microphone.isMuted ? "mic.slash.fill" : "mic.fill", title: microphone.title, detail: microphone.detail,
                tone: microphone.isMuted ? .alert : .plain
            ))
        case .awake:
            sleep.choose(sleep.isActive ? .asUsual : .awake)
            guard !isSeen(on: .overview) else { return }
            notices.show(Notice(
                symbol: sleep.isActive ? "sun.max.fill" : "moon.fill", title: sleep.wording.title, detail: sleep.problem?.words ?? sleep.wording.detail,
                tone: sleep.isActive ? .on : .plain
            ))
        case .warmUp:
            warmUp.wakeAll()
            guard !isSeen(on: .overview, .load) else { return }
            Task {
                await warmUp.settled()
                notices.show(Notice(symbol: "flame.fill", title: L("Разогрев", "Warm-up"), detail: warmUp.words.prefix(1).uppercased() + warmUp.words.dropFirst()))
                warmUp.forgetOutcome()
            }
        case .screenText:
            panel.close()
            Task { await copyScreenText() }
        case .color:
            panel.close()
            Task { await pickColor() }
        case .pastePlain:
            panel.close()
            historyWindow.close()
            Task { await pastePlain() }
        case .fixLayout:
            panel.close()
            Task { await fixLayout() }
        }
    }

    /// The answer is on the screen already, a notice would only repeat it. Other pages do not have it.
    private func isSeen(on pages: Page...) -> Bool { panel.isVisible || window.pageInFront.map(pages.contains) ?? false }

    /// What the clip holds, or an explanation why there is nothing any more.
    private func contents(of clip: Clip) -> ClipContents? {
        if let contents = history.contents(of: clip.id) { return contents }
        history.remove(clip.id)
        notices.show(Notice(symbol: "exclamationmark.triangle.fill", title: L("Этой копии больше нет", "This copy is gone"), detail: L("Её файл пропал с диска, поэтому она убрана из истории.", "Its file is missing from the disk, so it was taken out of the history.")))
        return nil
    }

    private func copy(_ clip: Clip) {
        guard let contents = contents(of: clip) else { return }
        Pasteboard.write(contents, to: .general)
    }

    private func paste(_ clip: Clip, plain: Bool) {
        guard let contents = contents(of: clip) else { return }
        Pasteboard.write((plain ? contents.withoutFormatting : nil) ?? contents, to: .general)
        history.moveToTop(clip.id)
        // In our own window there is nowhere to paste.
        if window.isInFront {
            notices.show(Notice(symbol: "doc.on.clipboard", title: L("В буфере", "On the clipboard"), detail: L("Вставь через ⌘V, куда нужно.", "Paste it with ⌘V wherever you like.")))
            return
        }
        guard canType(otherwise: L("Скопировано. Вставь через ⌘V", "Copied. Paste it with ⌘V")) else { return }
        Task { await Typist.paste() }
    }

    /// Only the words, however large the rest is.
    private func plainText() -> ClipContents? {
        guard watcher.access == .allowed else {
            showNoAccess()
            return nil
        }
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            notices.show(Notice(symbol: "textformat", title: L("В буфере нет текста", "There is no text on the clipboard")))
            return nil
        }
        return ClipContents(text: text)
    }

    private func showNoAccess() {
        notices.show(Notice(symbol: "hand.raised.fill", title: L("macOS не показывает буфер", "macOS hides the clipboard"), detail: L("Разреши Ricasso вставку из других приложений: Настройки, Конфиденциальность.", "Allow Ricasso to paste from other apps: System Settings, Privacy & Security.")))
    }

    private func pastePlain() async {
        guard let contents = plainText(), canType(otherwise: L("Для вставки нужен универсальный доступ", "Pasting needs Accessibility")) else { return }
        if await editor.paste(contents) == .noAccess { showNoAccess() }
    }

    private func stripFormatting() {
        guard let contents = plainText() else { return }
        Pasteboard.write(contents, to: .general, isSensitive: Pasteboard.isSensitive(.general))
        notices.show(Notice(symbol: "textformat", title: L("Оформление убрано", "Formatting removed"), detail: L("В буфере остался чистый текст.", "Only plain text is left on the clipboard.")))
    }

    private func fixLayout() async {
        guard canType(otherwise: L("Для раскладки нужен универсальный доступ", "Fixing the layout needs Accessibility")) else { return }
        let layout = history.layout
        var script: KeyboardLayout.Script?
        let outcome = await editor.edit { text in
            let fixed = layout.fix(text)
            script = fixed?.script
            return fixed?.text
        }
        switch outcome {
        case .replaced: if let script { InputSources.select(script) }
        case .busy: break
        case .noAccess: showNoAccess()
        case .nothingSelected: notices.show(Notice(symbol: "character.cursor.ibeam", title: L("Сначала выдели текст", "Select some text first")))
        case .nothingToChange: notices.show(Notice(symbol: "character.cursor.ibeam", title: L("Здесь нечего исправлять", "Nothing to fix here")))
        }
    }

    private func copyScreenText() async {
        guard ScreenText.isAllowed else {
            ScreenText.ask()
            notices.show(Notice(symbol: "text.viewfinder", title: L("Нужна запись экрана", "Screen recording is needed"), detail: L("Включи Ricasso в Настройках и попробуй ещё раз.", "Turn Ricasso on in System Settings and try again.")))
            return
        }
        guard let image = await ScreenText.capture() else { return }
        guard let text = try? await ScreenText.recognize(image) else {
            notices.show(Notice(symbol: "text.viewfinder", title: L("Не получилось прочитать", "Could not read it"), detail: L("macOS отказала. Попробуй ещё раз.", "macOS refused. Try again.")))
            return
        }
        guard !text.isEmpty else {
            notices.show(Notice(symbol: "text.viewfinder", title: L("Текста здесь не видно", "No text to be seen here")))
            return
        }
        put(text)
        notices.show(Notice(symbol: "text.viewfinder", title: L("Текст в буфере", "Text copied"), detail: String(text.prefix(80)).replacingOccurrences(of: "\n", with: " ")))
    }

    private func pickColor() async {
        guard let color = await ScreenColor.pick() else { return }
        put(color.hex)
        notices.show(Notice(symbol: "eyedropper", title: color.hex, detail: L("В буфере", "On the clipboard")))
    }

    /// Our own writes are skipped by the watcher, so what we made ourselves goes into the history by hand.
    private func put(_ text: String) {
        let contents = ClipContents(text: text)
        Pasteboard.write(contents, to: .general)
        guard preferences.values.remembersCopies else { return }
        history.add(contents, source: AppReference(bundleID: Bundle.main.bundleIdentifier ?? "", name: "Ricasso"))
    }

    private func canType(otherwise words: String) -> Bool {
        if Typist.isAllowed { return true }
        notices.show(Notice(symbol: "hand.raised.fill", title: words, detail: L("Разреши Ricasso универсальный доступ, и он будет вставлять сам.", "Give Ricasso Accessibility, and it will paste by itself.")))
        // The system dialog once is a question. Every time, it is a nuisance.
        if !hasAskedToType { Typist.ask() }
        hasAskedToType = true
        return false
    }

    // MARK: Settings

    @discardableResult
    private func register(_ shortcut: Shortcut?, for command: Command) -> String? {
        let isNews = hotkeyTroubles.removeValue(forKey: command) == nil
        do throws(Hotkeys.Failure) {
            try hotkeys.set(shortcut, for: command)
        } catch {
            hotkeyTroubles[command] = error == .taken ? L("Занято другой программой", "Taken by another app") : L("macOS не принимает это сочетание", "macOS does not accept this shortcut")
            if isNews { Journal.trouble("shortcut for \(command.rawValue): \(error)") }
        }
        return hotkeyTroubles[command]
    }

    /// A combination may have been taken by an app that is closed by now.
    private func retryShortcuts() {
        for command in hotkeyTroubles.keys { register(preferences.values.shortcuts[command], for: command) }
    }

    private func makeSettingsActions() -> SettingsActions {
        var actions = SettingsActions()
        actions.version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? L("без сборки", "not built")
        // First the words, then the choice: it is the choice that makes the windows draw themselves again.
        actions.setLanguage = { [weak self] choice in
            guard let self else { return }
            Language.current = choice.language
            preferences.values.language = choice
            showState()
            onLanguage()
        }
        actions.opensAtLogin = { SMAppService.mainApp.status == .enabled }
        actions.setOpensAtLogin = { [invitation] isOn in
            // Decided here, so the panel need not ask any more.
            invitation.decline()
            Self.setOpensAtLogin(isOn)
        }
        actions.assign = { [weak self] shortcut, command in
            guard let self else { return nil }
            guard preferences.assign(shortcut, to: command) else { return L("Уже занято внутри Ricasso", "Already used in Ricasso") }
            return register(shortcut, for: command)
        }
        actions.setRecording = { [weak self] isRecording in
            guard let self else { return }
            for (command, shortcut) in preferences.values.shortcuts { register(isRecording ? nil : shortcut, for: command) }
        }
        actions.troubles = { [weak self] in self?.hotkeyTroubles ?? [:] }
        actions.chooseApp = Self.chooseApp
        actions.clearHistory = { [history] in history.clear() }
        actions.isLidAllowed = { [consent] in consent.isGiven }
        actions.updates = updates
        actions.openSite = { Self.openPage("https://ricasso.dev") }
        actions.openReleases = { Self.openPage(SelfUpdate.releases.absoluteString) }
        actions.withdrawLidPermission = { [consent, sleep] in
            // The script gives sleep back by itself. If the dialog is dismissed, everything stays as it was.
            do { try await consent.withdraw() } catch { return }
            sleep.refresh()
        }
        actions.permissions = { [watcher, programs] in
            [
                PermissionState(id: "keys", title: L("Универсальный доступ", "Accessibility"), reason: L("Вставка из истории, исправление раскладки", "Pasting from the history, fixing the layout"), isGiven: Typist.isAllowed) {
                    Typist.ask()
                    Self.openPrivacy("Privacy_Accessibility")
                },
                PermissionState(id: "sound", title: L("Запись системного звука", "System audio recording"), reason: L("Громкость отдельных программ", "The volume of single apps"), isGiven: AudioCapture.isAllowed) {
                    Self.openPrivacy("Privacy_ScreenCapture")
                },
                PermissionState(id: "screen", title: L("Запись экрана", "Screen recording"), reason: L("Текст с экрана", "Text from the screen"), isGiven: ScreenText.isAllowed) {
                    ScreenText.ask()
                    Self.openPrivacy("Privacy_ScreenCapture")
                },
                PermissionState(id: "disk", title: L("Полный доступ к диску", "Full disk access"), reason: L("Удаление программ вместе с их файлами", "Removing apps together with their files"), isGiven: programs.seesEverything) {
                    Self.openPrivacy("Privacy_AllFiles")
                },
                PermissionState(id: "pasteboard", title: L("Вставка из других приложений", "Paste from other apps"), reason: L("История буфера", "Clipboard history"), isGiven: watcher.access == .allowed) {
                    Self.openPrivacy("Privacy_Pasteboard")
                },
            ]
        }
        return actions
    }

    private static func openPrivacy(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    private static func openPage(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    private static func chooseApp() -> AppReference? {
        let dialog = NSOpenPanel()
        dialog.directoryURL = URL(filePath: "/Applications")
        dialog.allowedContentTypes = [.application]
        guard dialog.runModal() == .OK, let url = dialog.url, let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        return AppReference(bundleID: id, name: url.deletingPathExtension().lastPathComponent)
    }

    // MARK: Opening at login

    private static let invitedKey = "hasAskedAboutLogin"

    /// Asked once, and only from the place where the app is going to stay.
    private static var shouldInvite: Bool {
        !UserDefaults.standard.bool(forKey: invitedKey) && Bundle.main.bundlePath.hasPrefix("/Applications/") && isUndecided(SMAppService.mainApp.status)
    }

    /// "Not found" is what macOS says about every app that has never asked. "Not registered" was on the list once.
    static func isUndecided(_ status: SMAppService.Status) -> Bool { status == .notFound || status == .notRegistered }

    private static func setOpensAtLogin(_ isOn: Bool) {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            Journal.trouble("opening at login: \(error.localizedDescription)")
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    // MARK: Apps

    private static func findRunningApps() -> [AppReference] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { AppReference(bundleID: $0, name: app.localizedName ?? $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Quitting

    func shutDown() async {
        Journal.note("quitting")
        following.forEach { $0.cancel() }
        watcher.stop()
        mixer.shutDown()
        microphone.shutDown()
        await sleep.shutDown()
        store?.flush()
    }
}

/// Stands in for the folder when it cannot be created: the disk is full, or the permissions are broken.
private final class MemoryClips: ClipStoring {
    var onFailure: (Clip.ID) -> Void = { _ in }
    private var contents: [Clip.ID: ClipContents] = [:]

    func loadClips() -> [Clip] { [] }
    func save(_ clips: [Clip]) {}
    func save(_ contents: ClipContents, for id: Clip.ID) { self.contents[id] = contents }
    func contents(for id: Clip.ID) -> ClipContents? { contents[id] }
    func removeContents(for id: Clip.ID) { contents[id] = nil }
}
