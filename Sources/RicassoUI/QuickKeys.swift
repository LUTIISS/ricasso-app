import RicassoCore
import SwiftUI

/// The row on top: four things that are switched many times a day. A key says what it is, how things stand, and hides the
/// details behind its arrow.
struct QuickKeys: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: Theme.Space.gap) {
            awake
            if model.sleep.hasLid { lid }
            microphone
            warmUp
        }
        .frame(height: 52)
    }

    // MARK: Sleep

    private var awake: some View {
        let isOn = model.sleep.mode == .awake && !isOutOfHand
        return QuickKey(
            title: L("Не спать", "Stay awake"), name: L("Не спать", "Stay awake"), state: isOn ? limitWords : model.sleep.isMacAwake ? L("уже не спит", "awake already") : L("спит сам", "sleeps as usual"), tone: isOn ? .on : .plain,
            icon: { LidIcon(isOpen: true, isLit: isOn) }, action: { model.sleep.choose(isOn ? .asUsual : .awake) }, items: { sleepItems(.awake) }
        )
        .help(model.sleep.wording.detail)
    }

    private var lid: some View {
        let isOn = model.sleep.mode == .awakeLidClosed || isOutOfHand
        return QuickKey(
            title: L("С крышкой", "Lid closed"), name: L("Не спать с закрытой крышкой", "Stay awake with the lid closed"), state: isOn ? lidWords : L("уснёт", "will sleep"), tone: isOn ? .on : .plain,
            icon: { LidIcon(isOpen: false, isLit: isOn) }, action: { model.sleep.choose(isOn ? .asUsual : .awakeLidClosed) }, items: { sleepItems(.awakeLidClosed) }
        )
        .help(isOutOfHand ? model.sleep.wording.detail : L("Mac не уснёт, даже если закрыть крышку", "The Mac stays awake even with the lid closed"))
    }

    /// The Mac is awake for a reason that was not chosen here.
    private var isOutOfHand: Bool { model.sleep.isDisabledElsewhere || model.sleep.isReturning }

    private var lidWords: String {
        if model.sleep.isReturning { return L("возвращаю сон…", "restoring…") }
        if model.sleep.isDisabledElsewhere { return L("кто-то включил", "set elsewhere") }
        return model.sleep.isSlow ? L("жду macOS…", "waiting…") : limitWords
    }

    private var limitWords: String {
        switch model.sleep.limit {
        case .none: L("без срока", "no time limit")
        case .date(let date): L("до \(SleepKeeper.time(date))", "until \(SleepKeeper.time(date))")
        case .app(let app): L("с \(app.name.shortAppName)", "with \(app.name.shortAppName)")
        }
    }

    private func sleepItems(_ mode: SleepMode) -> [ChoiceGroup] {
        let sleep = model.sleep
        let isHere = sleep.mode == mode
        func item(_ title: String, _ isOn: Bool, _ limit: @escaping () -> SleepLimit) -> Choice {
            Choice(title: title, isOn: isHere && isOn) { Self.start(mode, limit(), sleep) }
        }
        var times = [item(L("Пока не выключу", "Until I turn it off"), sleep.limit == .none) { .none }]
        times += SleepDuration.allCases.map { duration in item(duration.title, false) { .date(duration.end(from: .now)) } }
        if !model.apps.list.isEmpty {
            let apps = model.apps.list.map { app in
                Choice(title: app.name, appID: app.bundleID, isOn: isHere && sleep.limit == .app(app)) { [apps = model.apps] in
                    if apps.isRunning(app) { Self.start(mode, .app(app), sleep) }
                }
            }
            times.append(Choice(title: L("Пока открыта программа", "While an app is open"), isOn: false, more: [ChoiceGroup(choices: apps)]))
        }
        return [
            ChoiceGroup(title: mode == .awake ? L("Не спать", "Stay awake") : L("Не спать с закрытой крышкой", "Stay awake with the lid closed"), choices: times),
            ChoiceGroup(choices: [Choice(title: L("Не гасить экран", "Keep the display on"), isOn: sleep.keepsDisplayOn, staysOpen: true) { sleep.keepsDisplayOn.toggle() }]),
        ]
    }

    /// Choosing a time on a key also switches this key on.
    static func start(_ mode: SleepMode, _ limit: SleepLimit, _ sleep: SleepKeeper) {
        if sleep.mode != mode { sleep.choose(mode) }
        if sleep.mode == mode { sleep.choose(limit: limit) }
    }

    // MARK: Microphone

    private var microphone: some View {
        let keeper = model.microphone
        return QuickKey(
            title: L("Микрофон", "Microphone"), name: keeper.title, state: microphoneWords, tone: isMicrophoneDisobedient ? .warning : keeper.isMuted ? .off : .plain,
            icon: { Image(systemName: keeper.isMuted && !isMicrophoneDisobedient ? "mic.slash.fill" : "mic.fill").font(.system(size: 14, weight: .medium)) },
            action: keeper.toggleMute, items: { microphoneItems(keeper) }
        )
        .disabled(keeper.microphones.isEmpty)
        .help(keeper.trouble ?? keeper.detail)
    }

    /// Muted, and yet somebody hears. The key must not look as if all were well.
    private var isMicrophoneDisobedient: Bool { model.microphone.disobedient != nil || !model.microphone.leaks.isEmpty }

    private var microphoneWords: String {
        let keeper = model.microphone
        if keeper.microphones.isEmpty { return L("не подключён", "not connected") }
        if let leak = keeper.leaks.first { return L("но слышит \(leak.listener.shortAppName)", "but \(leak.listener.shortAppName) hears") }
        if keeper.disobedient != nil { return keeper.isMuted ? L("не выключился", "did not mute") : L("не включился", "did not unmute") }
        if keeper.isMuted { return L("выключен", "muted") }
        if keeper.problem != nil { return L("не переключился", "did not switch") }
        guard let name = keeper.listeners.first?.name else { return keeper.trouble == nil ? L("никто не слушает", "nobody listens") : L("кто-то его меняет", "keeps changing") }
        return keeper.listeners.count == 1 ? L("слушает \(name.shortAppName)", "used by \(name.shortAppName)") : L("слушают \(keeper.listeners.count)", "used by \(keeper.listeners.count) apps")
    }

    // MARK: Warm-up

    private var warmUp: some View {
        let warm = model.warmUp
        return QuickKey(
            title: L("Разогрев", "Warm-up"), name: L("Разбудить замёрзшие программы", "Wake the frozen apps"), state: warm.words, tone: warm.frozen.isEmpty ? .plain : .on,
            icon: { Image(systemName: warm.frozen.isEmpty ? "flame" : "snowflake").font(.system(size: 14, weight: .medium)) },
            action: warm.wakeAll,
            items: {
                if warm.frozen.isEmpty { return [ChoiceGroup(choices: [Choice(title: L("Замёрзших программ нет", "No app is frozen"), isEnabled: false)])] }
                return [ChoiceGroup(title: L("Разбудить", "Wake"), choices: warm.frozen.map { app in Choice(title: app.name, appID: app.bundleID) { warm.wakeUp(app) } })]
            }
        )
        .modifier(ForgetsOutcome(warmUp: warm))
        .help(L("Будит программы, которые macOS остановила. Ничего не закрывает и не теряет.", "Wakes the apps that macOS has stopped. Nothing is closed and nothing is lost."))
    }
}

extension QuickKeys {
    private func microphoneItems(_ keeper: MicrophoneKeeper) -> [ChoiceGroup] {
        let all = keeper.microphones
        let main = keeper.main
        let mainTitle = main.map { main in all.contains { $0.id == main.id } ? main.name : L("\(main.name), не подключён", "\(main.name), not connected") } ?? L("не выбран", "not chosen")
        return [
            ChoiceGroup(title: L("Слушать через", "Listen through"), choices: all.map { microphone in
                Choice(title: microphone.name, symbol: microphone.kind.inputSymbol, isOn: microphone.id == keeper.current?.id) { keeper.pick(microphone.id) }
            }),
            ChoiceGroup(title: L("Основной", "Main one"), choices: [
                Choice(title: mainTitle, symbol: "star", isOn: false, more: [ChoiceGroup(choices: all.map { microphone in
                    Choice(title: microphone.name, symbol: microphone.kind.inputSymbol, isOn: microphone.id == main?.id) { keeper.makeMain(microphone.id) }
                })]),
                Choice(title: L("Возвращать, если сменится", "Bring it back when it changes"), symbol: "arrow.uturn.backward", isOn: keeper.holdsMain, isEnabled: main != nil, staysOpen: true) {
                    keeper.setHoldsMain(!keeper.holdsMain)
                },
            ]),
        ]
    }
}

struct QuickKey<Icon: View>: View {
    let title: String
    /// For VoiceOver: the title alone says too little without the row around it.
    let name: String
    let state: String
    let tone: KeyButtonStyle.Tone
    @ViewBuilder let icon: Icon
    let action: () -> Void
    let items: () -> [ChoiceGroup]

    @Environment(Dropdown.self) private var dropdown
    @State private var place = CGRect.zero

    private var tint: Color {
        switch tone {
        case .on: Theme.accent
        case .off: Theme.alert
        case .warning: Theme.amber
        default: Theme.ink
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                icon.frame(width: 20).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.bodyStrong).lineLimit(1)
                    Text(state).font(Theme.monoSmall).foregroundStyle(tone == .plain ? Theme.inkMuted : tint).lineLimit(1).truncationMode(.tail)
                        .contentTransition(.opacity)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 11)
            // Leaves room for the arrow, which is a button of its own.
            .padding(.trailing, ArrowButton.width)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(KeyButtonStyle(radius: Theme.Radius.tile, tone: tone))
        .animation(Theme.shift, value: state)
        .accessibilityLabel(name)
        .accessibilityValue(state)
        .accessibilityAddTraits(tone == .plain ? [] : .isSelected)
        .overlay(alignment: .trailing) {
            ArrowButton(title: title, tint: tone == .plain ? Theme.inkMuted : tint, isOpen: dropdown.opened?.name == name) {
                dropdown.toggle(name, under: place, items)
            }
        }
        .reportsPlace { place = $0 }
    }
}

/// Opens the list of a key. It has a surface of its own under the pointer, so that one sees where the key ends.
private struct ArrowButton: View {
    let title: String
    let tint: Color
    let isOpen: Bool
    let toggle: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 26

    var body: some View {
        Button(action: toggle) {
            Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(isHovered || isOpen ? Theme.ink : tint)
                .rotationEffect(.degrees(isOpen ? 180 : 0))
                .frame(width: 18, height: 30)
                .background(isHovered || isOpen ? Theme.keyHover : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .frame(width: Self.width)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(Theme.hover, value: isHovered)
        .animation(reduceMotion ? nil : Theme.snap, value: isOpen)
        .accessibilityLabel(L("Подробнее: \(title)", "More: \(title)"))
    }
}

/// A Mac from the side, small. The lid moves when the state does.
struct LidIcon: View {
    let isOpen: Bool
    let isLit: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LidShape(angle: isOpen ? 108 : isLit ? 0 : 14)
            .stroke(style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
            .frame(width: 20, height: 15)
            .animation(reduceMotion ? nil : Theme.snap, value: isLit)
            .accessibilityHidden(true)
    }
}

private nonisolated struct LidShape: Shape {
    var angle: Double

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let length = rect.width * 0.68
        let hinge = CGPoint(x: rect.minX + rect.width * 0.27, y: rect.maxY - 1)
        let lift: CGFloat = angle < 5 ? 3.4 : 0
        let radians = angle * .pi / 180
        return Path { path in
            path.move(to: hinge)
            path.addLine(to: CGPoint(x: hinge.x + length, y: hinge.y))
            path.move(to: CGPoint(x: hinge.x, y: hinge.y - lift))
            path.addLine(to: CGPoint(x: hinge.x + length * 0.96 * cos(radians), y: hinge.y - lift - length * 0.96 * sin(radians)))
        }
    }
}

extension SleepDuration {
    var title: String {
        switch self {
        case .halfAnHour: L("30 минут", "30 minutes")
        case .hour: L("1 час", "1 hour")
        case .twoHours: L("2 часа", "2 hours")
        case .fourHours: L("4 часа", "4 hours")
        case .untilMorning: L("До 8 утра", "Until 8 in the morning")
        }
    }
}
