import Foundation
import Observation

/// Everything the user has set, in one place and in one record.
@Observable
public final class Preferences {
    public nonisolated enum ClipAge: Int, Codable, CaseIterable, Sendable {
        case day = 1, week = 7, month = 30, forever = 0

        public var seconds: TimeInterval? { self == .forever ? nil : TimeInterval(rawValue) * 86_400 }
    }

    public nonisolated enum LanguageChoice: String, Codable, CaseIterable, Sendable {
        /// The one macOS asks for.
        case system
        case russian = "ru"
        case english = "en"

        public var language: Language { Language(rawValue: rawValue) ?? .preferred() }
    }

    /// What the icon in the menu bar and the shortcut open.
    public nonisolated enum Opening: String, Codable, CaseIterable, Sendable {
        /// The panel under the icon, like any other menu bar app.
        case underIcon
        /// The same panel in the middle of the screen, like Spotlight.
        case middle
        /// An ordinary window that stays open, with all the pages.
        case window
    }

    public nonisolated struct Values: Codable, Equatable, Sendable {
        public var shortcuts: [Command: Shortcut]
        public var language = LanguageChoice.system
        public var opening = Opening.underIcon
        /// Looks for a new version once a day and installs it at the next start.
        public var updatesItself = true
        public var keepsDisplayOn = false
        public var batteryFloor = 15
        public var remembersCopies = true
        /// The last copies on the panel. Some prefer that nobody sees them over the shoulder.
        public var showsCopies = true
        public var clipCount = 200
        public var clipAge = ClipAge.month
        public var ignoredApps: [AppReference] = []
        public var volumes: [String: Mixer.Setting] = [:]
        public var microphone = MicrophoneKeeper.Memory()

        public init() {
            shortcuts = Dictionary(uniqueKeysWithValues: Command.allCases.compactMap { command in command.defaultShortcut.map { (command, $0) } })
        }

        /// A record from an older version lacks the newer fields: they get their defaults, the rest is kept. One from a newer
        /// version may hold values this one does not know: then only these are lost.
        public init(from decoder: any Decoder) throws {
            self.init()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func read<Value: Decodable>(_ key: CodingKeys, into value: inout Value) {
                if let stored = try? container.decodeIfPresent(Value.self, forKey: key) { value = stored }
            }
            if let stored = try? container.decodeIfPresent(LossyShortcuts.self, forKey: .shortcuts) { shortcuts = stored.known }
            // A record without this field comes from the time when the app spoke only Russian. Whoever has used it since then
            // should not find it in another language one morning.
            language = container.contains(.language) ? .system : .russian
            read(.language, into: &language)
            read(.opening, into: &opening)
            read(.updatesItself, into: &updatesItself)
            read(.keepsDisplayOn, into: &keepsDisplayOn)
            read(.batteryFloor, into: &batteryFloor)
            read(.remembersCopies, into: &remembersCopies)
            read(.showsCopies, into: &showsCopies)
            read(.clipCount, into: &clipCount)
            // Rather keep copies for too long than throw them away because of a word nobody understands.
            if container.contains(.clipAge) { clipAge = (try? container.decode(ClipAge.self, forKey: .clipAge)) ?? .forever }
            read(.ignoredApps, into: &ignoredApps)
            read(.volumes, into: &volumes)
            read(.microphone, into: &microphone)
        }
    }

    /// The dictionary is stored as a list: a command, its shortcut, the next command.
    private nonisolated struct LossyShortcuts: Decodable {
        var known: [Command: Shortcut] = [:]

        init(from decoder: any Decoder) throws {
            var list = try decoder.unkeyedContainer()
            while !list.isAtEnd {
                let command = Command(rawValue: try list.decode(String.self))
                let shortcut = try list.decode(Shortcut.self)
                if let command { known[command] = shortcut }
            }
        }
    }

    public var values: Values {
        didSet { if values != oldValue { save() } }
    }

    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "preferences"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Values.self, from: $0) } ?? Values()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(values) else { return }
        defaults.set(data, forKey: Self.key)
    }

    /// `false` when another command already has this shortcut.
    @discardableResult
    public func assign(_ shortcut: Shortcut?, to command: Command) -> Bool {
        if let shortcut, values.shortcuts.contains(where: { $0.key != command && $0.value == shortcut }) { return false }
        values.shortcuts[command] = shortcut
        return true
    }
}
