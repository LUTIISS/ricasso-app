import AppKit
import RicassoCore
import SwiftUI

/// A permission macOS gives by hand, in System Settings.
public struct PermissionState: Identifiable {
    public let id: String
    public let title: String
    public let reason: String
    public let isGiven: Bool
    public let open: () -> Void

    public init(id: String, title: String, reason: String, isGiven: Bool, open: @escaping () -> Void) {
        self.id = id
        self.title = title
        self.reason = reason
        self.isGiven = isGiven
        self.open = open
    }
}

/// What the settings window asks the app to do.
public struct SettingsActions {
    public var permissions: () -> [PermissionState] = { [] }
    public var setLanguage: (Preferences.LanguageChoice) -> Void = { _ in }
    public var opensAtLogin: () -> Bool = { false }
    public var setOpensAtLogin: (Bool) -> Void = { _ in }
    /// `nil` when the shortcut works, otherwise why it does not.
    public var assign: (Shortcut?, Command) -> String? = { _, _ in nil }
    /// Shortcuts that do not work right now, and why.
    public var troubles: () -> [Command: String] = { [:] }
    /// Shortcuts must not fire while a new one is being recorded.
    public var setRecording: (Bool) -> Void = { _ in }
    public var chooseApp: () -> AppReference? = { nil }
    public var clearHistory: () -> Void = {}
    public var isLidAllowed: () -> Bool = { false }
    public var withdrawLidPermission: () async -> Void = {}
    public var version = ""
    public var updates: Updates?
    /// Where the new version can be fetched by hand, and where it is written what is new in it.
    public var openSite: () -> Void = {}
    public var openReleases: () -> Void = {}

    public init() {}
}

/// The settings are a page of the window. The rows are plain macOS ones on purpose: here familiar beats special.
struct SettingsPage: View {
    enum Pane: CaseIterable {
        case general, shortcuts, sleep, clipboard

        var title: String {
            switch self {
            case .general: L("Общие", "General")
            case .shortcuts: L("Клавиши", "Shortcuts")
            case .sleep: L("Сон", "Sleep")
            case .clipboard: L("Буфер", "Clipboard")
            }
        }
    }

    let preferences: Preferences
    let actions: SettingsActions
    @State var pane = Pane.general

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(Pane.allCases, id: \.self) { pane in
                    let isOpen = self.pane == pane
                    Button { self.pane = pane } label: {
                        Text(pane.title).font(Theme.mono).foregroundStyle(isOpen ? Theme.ink : Theme.inkMuted)
                            .padding(.horizontal, 12).frame(height: 26)
                            .background(isOpen ? Theme.keyHover : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small + 1, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOpen ? .isSelected : [])
                }
            }
            .padding(2)
            .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous))
            Group {
                switch pane {
                case .general: GeneralSettings(preferences: preferences, actions: actions)
                case .shortcuts: ShortcutSettings(preferences: preferences, actions: actions)
                case .sleep: SleepSettings(preferences: preferences, actions: actions)
                case .clipboard: ClipboardSettings(preferences: preferences, actions: actions)
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: 620)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct FormLook: ViewModifier {
    @Environment(\.liesFlat) private var liesFlat

    func body(content: Content) -> some View {
        if liesFlat { content.formStyle(.columns) } else { content.formStyle(.grouped) }
    }
}

private struct GeneralSettings: View {
    @Bindable var preferences: Preferences
    let actions: SettingsActions
    @State private var opensAtLogin = false
    @State private var permissions: [PermissionState] = []

    var body: some View {
        Form {
            Section(L("Как открывать Ricasso", "How Ricasso opens")) {
                OpeningPicker(selection: $preferences.values.opening)
                Toggle(L("Открывать при входе в систему", "Open at login"), isOn: Binding(get: { opensAtLogin }, set: { value in
                    actions.setOpensAtLogin(value)
                    opensAtLogin = actions.opensAtLogin()
                }))
            }
            Section(L("Разрешения macOS", "Permissions of macOS")) {
                ForEach(permissions) { permission in
                    LabeledContent {
                        if permission.isGiven {
                            Label(L("Есть", "Given"), systemImage: "checkmark").labelStyle(.titleAndIcon).foregroundStyle(.secondary)
                        } else {
                            Button(L("Открыть Настройки", "Open Settings"), action: permission.open).accessibilityLabel(L("Открыть Настройки: \(permission.title)", "Open Settings: \(permission.title)"))
                        }
                    } label: {
                        Text(permission.title)
                        Text(permission.reason)
                    }
                }
            }
            Section {
                // Both languages at once: whoever lands in the wrong one has to find the way out.
                Picker("Язык · Language", selection: Binding(get: { preferences.values.language }, set: { actions.setLanguage($0) })) {
                    Text(L("Как в macOS", "Same as macOS")).tag(Preferences.LanguageChoice.system)
                    Text("Русский").tag(Preferences.LanguageChoice.russian)
                    Text("English").tag(Preferences.LanguageChoice.english)
                }
            }
            Section {
                if let updates = actions.updates, updates.canReplaceItself {
                    Toggle(L("Обновляться самому", "Keep Ricasso up to date"), isOn: $preferences.values.updatesItself)
                }
                LabeledContent {
                    if let updates = actions.updates { UpdateState(updates: updates, openSite: actions.openSite) }
                } label: {
                    Text(L("Версия \(actions.version)", "Version \(actions.version)"))
                    if let words = actions.updates?.words { Text(words) }
                }
            } footer: {
                HStack(alignment: .top) {
                    Text(L("Раз в день Ricasso спрашивает у GitHub, нет ли новой версии. Больше он в сеть не выходит.", "Once a day Ricasso asks GitHub whether there is a new version. It never goes online for anything else."))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 12)
                    Button(L("Что нового", "What is new"), action: actions.openReleases).buttonStyle(.link)
                }
                .font(.footnote)
            }
        }
        .modifier(FormLook())
        .onAppear(perform: look)
        // The user comes back from System Settings: the answer may have changed.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func look() {
        opensAtLogin = actions.opensAtLogin()
        permissions = actions.permissions()
    }
}

/// The one button that makes sense right now.
private struct UpdateState: View {
    let updates: Updates
    let openSite: () -> Void

    var body: some View {
        switch updates.state {
        case .looking, .fetching: ProgressView().controlSize(.small).accessibilityLabel(updates.words ?? "")
        case .ready(let version):
            Button(L("Обновить до \(version)", "Update to \(version)"), action: updates.install).disabled(updates.hold() != nil)
        case .byHand(let version): Button(L("Скачать \(version)", "Get \(version)"), action: openSite)
        case .quiet, .failed: Button(L("Проверить", "Check"), action: updates.look)
        }
    }
}

extension Updates {
    /// What the settings say under the version.
    var words: String? {
        switch state {
        case .quiet: lastLook.map { L("Новее нет, проверено \($0.agoWords)", "The newest one, checked \($0.agoWords)") }
        case .looking: L("Смотрю, есть ли новая…", "Looking for a new one…")
        case .fetching(let version): L("Скачиваю \(version)…", "Fetching \(version)…")
        case .ready(let version):
            switch hold() {
            case nil: L("Вышла \(version). Перезапуск займёт секунду.", "\(version) is out. Restarting takes a second.")
            case .sleep: L("Вышла \(version). Поставится, когда Mac снова можно будет уснуть.", "\(version) is out. It is installed once the Mac may sleep again.")
            case .microphone: L("Вышла \(version). Поставится, когда включишь микрофон.", "\(version) is out. It is installed once the microphone is on again.")
            case .sound: L("Вышла \(version). Поставится, когда вернёшь громкость программам.", "\(version) is out. It is installed once the apps have their volume back.")
            case .files: L("Вышла \(version). Поставится, когда закончится удаление.", "\(version) is out. It is installed once the removal is done.")
            }
        case .byHand(let version): L("Вышла \(version), но заменить себя Ricasso отсюда не может.", "\(version) is out, but Ricasso cannot replace itself here.")
        case .failed(let reason): reason
        }
    }
}

/// Three small screens, each with what appears on it. A picture says it faster than a sentence.
private struct OpeningPicker: View {
    @Binding var selection: Preferences.Opening

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(Preferences.Opening.allCases, id: \.self) { opening in
                let isChosen = opening == selection
                Button { selection = opening } label: {
                    VStack(spacing: 8) {
                        Sketch(opening: opening, isChosen: isChosen).frame(height: 74)
                        Text(opening.title).font(Theme.small).foregroundStyle(isChosen ? Theme.ink : Theme.inkMuted)
                            .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    }
                    .padding(8)
                }
                .buttonStyle(KeyButtonStyle(radius: Theme.Radius.tile, tone: isChosen ? .on : .plain))
                .accessibilityLabel(opening.title)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Как открывать Ricasso", "How Ricasso opens"))
    }

    private struct Sketch: View {
        let opening: Preferences.Opening
        let isChosen: Bool

        var body: some View {
            Canvas { context, size in
                let screen = CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5)
                context.fill(Path(roundedRect: screen, cornerRadius: 5), with: .color(Theme.well))
                context.stroke(Path(roundedRect: screen, cornerRadius: 5), with: .color(Theme.line), lineWidth: 1)
                context.fill(Path(CGRect(x: 1, y: 1, width: size.width - 2, height: 8)), with: .color(Theme.key))
                let accent = isChosen ? Theme.accent : Theme.inkFaint
                // The icon in the menu bar.
                let icon = CGRect(x: size.width * 0.72, y: 3, width: 6, height: 4)
                context.fill(Path(roundedRect: icon, cornerRadius: 1.5), with: .color(accent))
                switch opening {
                case .underIcon: plate(CGRect(x: icon.midX - 24, y: 13, width: 48, height: 29), context, accent)
                case .middle: plate(CGRect(x: size.width / 2 - 24, y: (size.height - 29) / 2 + 2, width: 48, height: 29), context, accent)
                case .window:
                    let frame = CGRect(x: size.width / 2 - 36, y: 16, width: 72, height: 49)
                    plate(frame, context, accent)
                    context.fill(Path(CGRect(x: frame.minX + 17, y: frame.minY + 1, width: 1, height: frame.height - 2)), with: .color(accent.opacity(0.5)))
                    for index in 0..<4 {
                        context.fill(Path(roundedRect: CGRect(x: frame.minX + 4, y: frame.minY + 10 + CGFloat(index) * 7, width: 9, height: 2.5), cornerRadius: 1), with: .color(accent.opacity(0.7)))
                    }
                }
            }
            .accessibilityHidden(true)
        }

        private func plate(_ rect: CGRect, _ context: GraphicsContext, _ color: Color) {
            context.fill(Path(roundedRect: rect, cornerRadius: 3.5), with: .color(color.opacity(0.22)))
            context.stroke(Path(roundedRect: rect, cornerRadius: 3.5), with: .color(color), lineWidth: 1.2)
        }
    }
}

extension Preferences.Opening {
    var title: String {
        switch self {
        case .underIcon: L("Панель под значком", "Panel under the icon")
        case .middle: L("Панель посередине экрана", "Panel in the middle")
        case .window: L("Окно со всеми разделами", "Window with all pages")
        }
    }
}

private struct ShortcutSettings: View {
    let preferences: Preferences
    let actions: SettingsActions
    @State private var problems: [Command: String] = [:]

    var body: some View {
        Form {
            Section {
                ForEach(Command.allCases, id: \.self) { command in
                    LabeledContent {
                        ShortcutRecorder(shortcut: preferences.values.shortcuts[command], title: command.title, setRecording: actions.setRecording) { shortcut in
                            problems[command] = actions.assign(shortcut, command)
                        }
                    } label: {
                        Text(command.title)
                        if let problem = problems[command] { Text(problem).foregroundStyle(Theme.alert) }
                    }
                }
            } footer: {
                Text(L("Нажми на поле и набери сочетание. Escape отменяет, Delete убирает.", "Click a field and press the shortcut. Escape cancels, Delete removes it."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .modifier(FormLook())
        .onAppear { problems = actions.troubles() }
    }
}

private struct SleepSettings: View {
    @Bindable var preferences: Preferences
    let actions: SettingsActions
    @State private var isLidAllowed = false

    var body: some View {
        Form {
            Section {
                Picker(L("На батарее вернуть сон, когда останется", "On battery, bring sleep back at"), selection: $preferences.values.batteryFloor) {
                    ForEach([5, 10, 15, 20, 30, 50], id: \.self) { Text($0.percent).tag($0) }
                }
                Toggle(L("Не гасить экран, пока Mac не спит", "Keep the display on while the Mac stays awake"), isOn: $preferences.values.keepsDisplayOn)
            }
            Section {
                LabeledContent {
                    if isLidAllowed {
                        Button(L("Убрать…", "Remove…")) {
                            Task {
                                await actions.withdrawLidPermission()
                                isLidAllowed = actions.isLidAllowed()
                            }
                        }
                    } else {
                        Text(L("Спросится при первом включении", "Asked for the first time you use it")).foregroundStyle(.secondary)
                    }
                } label: {
                    Text(L("Работа с закрытой крышкой", "Working with the lid closed"))
                    Text(L("Одно правило в /etc/sudoers.d: выключать и включать сон без пароля. Больше оно ничего не разрешает.", "One rule in /etc/sudoers.d: switching sleep off and on without a password. It allows nothing else."))
                }
            }
        }
        .modifier(FormLook())
        .onAppear { isLidAllowed = actions.isLidAllowed() }
    }
}

private struct ClipboardSettings: View {
    @Bindable var preferences: Preferences
    let actions: SettingsActions
    @State private var isClearing = false

    var body: some View {
        Form {
            Section {
                Toggle(L("Запоминать, что я копирую", "Remember what I copy"), isOn: $preferences.values.remembersCopies)
                Toggle(L("Показывать последние копии на панели", "Show the last copies on the panel"), isOn: $preferences.values.showsCopies)
                Picker(L("Хранить последних копий", "Copies to keep"), selection: $preferences.values.clipCount) {
                    ForEach([50, 200, 500, 1000], id: \.self) { Text("\($0)").tag($0) }
                }
                Picker(L("Удалять старше", "Delete after"), selection: $preferences.values.clipAge) {
                    Text(L("Дня", "A day")).tag(Preferences.ClipAge.day)
                    Text(L("Недели", "A week")).tag(Preferences.ClipAge.week)
                    Text(L("Месяца", "A month")).tag(Preferences.ClipAge.month)
                    Text(L("Никогда", "Never")).tag(Preferences.ClipAge.forever)
                }
            } footer: {
                Text(L("История лежит только на этом Mac. Закреплённое не удаляется само.", "The history stays on this Mac. Pinned copies are never deleted by themselves."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section(L("Не запоминать из программ", "Do not remember from")) {
                ForEach(preferences.values.ignoredApps, id: \.bundleID) { app in
                    LabeledContent {
                        Button(L("Убрать", "Remove")) { preferences.values.ignoredApps.removeAll { $0 == app } }.accessibilityLabel(L("Убрать \(app.name)", "Remove \(app.name)"))
                    } label: {
                        HStack { AppIcon(id: app.bundleID, size: 18); Text(app.name) }
                    }
                }
                Button(L("Добавить программу…", "Add an app…")) {
                    guard let app = actions.chooseApp(), !preferences.values.ignoredApps.contains(app) else { return }
                    preferences.values.ignoredApps.append(app)
                }
            }
            Section {
                Button(L("Очистить историю…", "Clear the history…"), role: .destructive) { isClearing = true }
                    .confirmationDialog(L("Очистить историю буфера?", "Clear the clipboard history?"), isPresented: $isClearing) {
                        Button(L("Очистить", "Clear"), role: .destructive, action: actions.clearHistory)
                        Button(L("Отмена", "Cancel"), role: .cancel) {}
                    } message: {
                        Text(L("Закреплённое останется. Остальное вернуть нельзя.", "Pinned copies stay. The rest cannot be brought back."))
                    }
            }
        }
        .modifier(FormLook())
    }
}

/// A field that listens for one key combination.
struct ShortcutRecorder: View {
    let shortcut: Shortcut?
    let title: String
    let setRecording: (Bool) -> Void
    let record: (Shortcut?) -> Void

    @State private var monitor: Any?
    @State private var hint: String?

    private var isRecording: Bool { monitor != nil }

    var body: some View {
        Button {
            if isRecording { stop() } else { start() }
        } label: {
            Text(isRecording ? hint ?? L("Набери сочетание…", "Press a shortcut…") : shortcut?.text ?? L("Не задано", "Not set"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isRecording ? Theme.accent : shortcut == nil ? Color.secondary : Color.primary)
                .frame(minWidth: 150)
        }
        .accessibilityLabel(L("Сочетание: \(title)", "Shortcut: \(title)"))
        .accessibilityValue(shortcut?.text ?? L("не задано", "not set"))
        .onDisappear(perform: stop)
        // All shortcuts sleep during the recording. Somebody who walks away in the middle of it would lose the mute key.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        hint = nil
        setRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Self.reading(keyCode: event.keyCode, flags: event.modifierFlags) {
            case .cancel: stop()
            case .remove: stop(); record(nil)
            case .notAllowed: hint = L("Добавь ⌘ или ⌃", "Add ⌘ or ⌃")
            case .shortcut(let shortcut): stop(); record(shortcut)
            }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        setRecording(false)
    }

    enum Reading: Equatable {
        case cancel, remove, notAllowed
        case shortcut(Shortcut)
    }

    static func reading(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Reading {
        let modifiers = Shortcut.Modifiers(flags)
        let escape: UInt16 = 53
        let backspace: UInt16 = 51
        let forwardDelete: UInt16 = 117
        if modifiers.isEmpty, keyCode == escape { return .cancel }
        if modifiers.isEmpty, keyCode == backspace || keyCode == forwardDelete { return .remove }
        let shortcut = Shortcut(keyCode: UInt32(keyCode), modifiers: modifiers)
        return shortcut.isAllowed ? .shortcut(shortcut) : .notAllowed
    }
}

extension Shortcut.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }
}
