import Foundation
import Synchronization

/// The two languages of the app.
///
/// The words are not kept in files of their own. Both versions of a phrase stand next to each other in the code, so whoever
/// changes one of them sees the other, and a missing translation does not compile.
public nonisolated enum Language: String, Codable, CaseIterable, Sendable {
    case russian = "ru"
    case english = "en"

    private static let chosen = Mutex(Language.russian)

    /// Set by the app when it starts and in the settings.
    public static var current: Language {
        get { chosen.withLock(\.self) }
        set { chosen.withLock { $0 = newValue } }
    }

    /// The first of the languages of this Mac that the app speaks. English for everybody else.
    public static func preferred(among languages: [String] = Locale.preferredLanguages) -> Language {
        languages.lazy.compactMap { Language(rawValue: String($0.prefix { $0 != "-" && $0 != "_" })) }.first ?? .english
    }

    /// For dates and numbers. The clock is the one of this Mac: English with a 24-hour clock is nothing unusual.
    public var locale: Locale {
        switch self {
        case .russian: return Locale(identifier: "ru_RU")
        case .english:
            var components = Locale.Components(identifier: "en_US")
            components.hourCycle = Locale.current.hourCycle
            return Locale(components: components)
        }
    }
}

/// The words for the current language.
public nonisolated func L(_ russian: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    Language.current == .russian ? russian() : english()
}
