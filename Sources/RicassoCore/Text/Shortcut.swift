import Foundation

/// A key combination that works in every app.
public nonisolated struct Shortcut: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)

        /// In the order macOS writes them.
        public var symbols: [String] {
            [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].compactMap { contains($0.0) ? $0.1 : nil }
        }
    }

    /// The virtual key code: the place on the keyboard, whatever the layout.
    public let keyCode: UInt32
    public let modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Without Command or Control the combination would type a character instead. Function keys type nothing.
    public var isAllowed: Bool {
        modifiers.contains(.command) || modifiers.contains(.control) || Self.functionKeys[keyCode] != nil
    }

    public var keys: [String] { modifiers.symbols + [Self.name(of: keyCode)] }
    public var text: String { keys.joined() }

    public static func name(of keyCode: UInt32) -> String {
        letters[keyCode] ?? functionKeys[keyCode] ?? special[keyCode] ?? "?"
    }

    private static let letters: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 50: "`",
    ]
    private static let functionKeys: [UInt32: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11",
        111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]
    private static var special: [UInt32: String] { [
        36: "↩", 48: "⇥", 49: L("Пробел", "Space"), 51: "⌫", 53: "⎋", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ] }
}

/// Everything that can be started from the keyboard.
public nonisolated enum Command: String, CaseIterable, Codable, Sendable {
    case panel, history, mute, screenText, color, pastePlain, fixLayout, awake, warmUp

    public var title: String {
        switch self {
        case .panel: L("Открыть Ricasso", "Open Ricasso")
        case .history: L("История буфера", "Clipboard history")
        case .mute: L("Микрофон", "Microphone")
        case .screenText: L("Текст с экрана", "Text from the screen")
        case .color: L("Цвет с экрана", "Color from the screen")
        case .pastePlain: L("Вставить без оформления", "Paste as plain text")
        case .fixLayout: L("Исправить раскладку", "Fix the keyboard layout")
        case .awake: L("Не спать", "Stay awake")
        case .warmUp: L("Разбудить программы", "Wake the apps")
        }
    }

    /// Only the two that are needed many times a day. The rest is empty until asked for: every default is a combination
    /// taken away from other apps.
    public var defaultShortcut: Shortcut? {
        switch self {
        case .history: Shortcut(keyCode: 9, modifiers: [.control, .command])
        case .mute: Shortcut(keyCode: 46, modifiers: [.control, .command])
        default: nil
        }
    }
}
