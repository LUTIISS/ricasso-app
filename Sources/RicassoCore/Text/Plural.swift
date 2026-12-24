import Foundation

/// A number with its noun: 1 знак, 2 знака, 5 знаков, 11 знаков, 21 знак.
public nonisolated func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
    let tens = abs(count) % 100
    let units = abs(count) % 10
    let word = (11...14).contains(tens) ? many : units == 1 ? one : (2...4).contains(units) ? few : many
    return "\(count.formatted(.number.locale(Language.russian.locale))) \(word)"
}

/// The same in English: 1 cycle, 87 cycles.
public nonisolated func counted(_ count: Int, _ one: String, _ many: String) -> String {
    "\(count.formatted(.number.locale(Language.english.locale))) \(abs(count) == 1 ? one : many)"
}

extension Int {
    /// 37 %, and 37% in English.
    public nonisolated var percent: String { L("\(self) %", "\(self)%") }
}
