import Foundation

/// Two keyboard layouts laid over each other: which characters share a key.
///
/// Turns `ghbdtn` into `привет` and back. The search uses it to forgive the wrong layout, and "fix the layout" uses it to
/// rewrite the selected text.
public nonisolated struct KeyboardLayout: Equatable, Sendable {
    public enum Script: Sendable {
        case latin, cyrillic
    }

    private let latinToCyrillic: [Character: Character]
    private let cyrillicToLatin: [Character: Character]

    /// `latin` and `cyrillic` list the characters of the same keys in the same order.
    public init(latin: some Sequence<Character>, cyrillic: some Sequence<Character>) {
        let pairs = Array(zip(latin, cyrillic))
        // One character can sit on two keys (a period does in Russian). The first key listed wins.
        latinToCyrillic = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        cyrillicToLatin = Dictionary(pairs.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// QWERTY and the PC flavour of ЙЦУКЕН. Used until the real layouts of this Mac are read.
    public static let standard = KeyboardLayout(
        latin: #"qwertyuiop[]asdfghjkl;'zxcvbnm,./`QWERTYUIOP{}ASDFGHJKL:"ZXCVBNM<>?~@#$^&"#,
        cyrillic: #"йцукенгшщзхъфывапролджэячсмитьбю.ёЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ,Ё"№;:?"#
    )

    /// The script most letters of the text belong to, or `nil` when there are no letters of either.
    public static func script(of text: String) -> Script? {
        var latin = 0
        var cyrillic = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            case 0x400...0x4FF: cyrillic += 1
            default: break
            }
        }
        if latin == 0, cyrillic == 0 { return nil }
        return latin >= cyrillic ? .latin : .cyrillic
    }

    public func convert(_ text: String, to script: Script) -> String {
        let table = script == .cyrillic ? latinToCyrillic : cyrillicToLatin
        return String(text.map { table[$0] ?? $0 })
    }

    /// Rewrites text typed in the wrong layout. `nil` when there is nothing to rewrite.
    public func fix(_ text: String) -> (text: String, script: Script)? {
        guard let script = Self.script(of: text) else { return nil }
        let target: Script = script == .latin ? .cyrillic : .latin
        return (convert(text, to: target), target)
    }
}
