import Foundation

/// The state of sleep in one sentence. The panel, the menu bar tooltip and VoiceOver all say the same words.
public nonisolated struct SleepWording: Equatable, Sendable {
    public var title: String
    public var detail: String

    public init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }
}

extension SleepKeeper {
    public var wording: SleepWording {
        if isReturning { return SleepWording(title: L("Сон ещё не вернулся", "Sleep is not back yet"), detail: L("macOS не дал с первого раза. Пробую снова.", "macOS refused at first. Trying again.")) }
        if isDisabledElsewhere {
            return SleepWording(title: L("Сон выключен не здесь", "Sleep is off, but not from here"), detail: L("Mac не уснёт даже закрытым: так решили в другой программе или учётке.", "The Mac stays awake even when shut: another app or account has decided so."))
        }
        switch mode {
        case .asUsual:
            return SleepWording(title: L("Спит как обычно", "Sleeps as usual"), detail: ending.map(Self.explain) ?? (hasLid ? L("Уснёт сам или когда закроешь крышку.", "It will fall asleep by itself or when you close the lid.") : L("Уснёт сам, если его не трогать.", "It will fall asleep by itself when left alone.")))
        case .awake:
            return SleepWording(title: L("Не уснёт\(limitWords)", "Stays awake\(limitWords)"), detail: hasLid ? L("Пока крышка открыта.", "As long as the lid is open.") : displayWords)
        case .awakeLidClosed:
            if isSlow { return SleepWording(title: L("Не уснёт\(limitWords)", "Stays awake\(limitWords)"), detail: L("macOS ещё переключает сон. Крышку пока не закрывай.", "macOS is still switching sleep. Do not close the lid yet.")) }
            return SleepWording(title: L("Не уснёт\(limitWords)", "Stays awake\(limitWords)"), detail: L("Крышку можно закрыть.", "You can close the lid.") + (batteryWords.map { " " + $0 } ?? ""))
        }
    }

    private var limitWords: String {
        switch limit {
        case .none: ""
        case .date(let date): L(" до \(Self.time(date))", " until \(Self.time(date))")
        case .app(let app): L(", пока открыт \(app.name)", " while \(app.name) is open")
        }
    }

    private var displayWords: String {
        keepsDisplayOn ? L("Экран не погаснет.", "The display stays on.") : L("Экран погаснет как обычно.", "The display turns off as usual.")
    }

    private var batteryWords: String? {
        guard let battery, battery.isDischarging else { return nil }
        return L("На \(batteryFloor) % уснёт сам.", "At \(batteryFloor)% it goes to sleep.")
    }

    static func explain(_ ending: SleepEnding) -> String {
        switch ending {
        case .timeUp: L("Время вышло, сон вернулся.", "Time is up, sleep is back.")
        case .appClosed(let name): L("\(name) закрыт, сон вернулся.", "\(name) has closed, sleep is back.")
        case .batteryLow(let level): L("Осталось \(level) % заряда, сон вернулся.", "\(level)% of charge left, sleep is back.")
        case .tooHot: L("Mac перегрелся, сон вернулся.", "The Mac got too hot, sleep is back.")
        case .returnedElsewhere: L("Сон вернули в другом месте.", "Sleep was brought back elsewhere.")
        }
    }

    public static func time(_ date: Date, locale: Locale = Language.current.locale, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }
}
