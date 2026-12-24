/// "0.3.1", compared number by number: 0.10 comes after 0.9.
public nonisolated struct Version: Comparable, Hashable, Sendable, CustomStringConvertible {
    private let numbers: [Int]

    /// With or without the letter of a tag: "v0.3.1". Anything else is not a version people should get.
    public init?(_ text: String) {
        let parts = (text.hasPrefix("v") ? text.dropFirst() : text[...]).split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy(\.isASCII) && part.allSatisfy(\.isNumber) ? Int(part) : nil }
        guard (1...4).contains(parts.count), numbers.count == parts.count else { return nil }
        self.numbers = numbers
    }

    public var description: String { numbers.map(String.init).joined(separator: ".") }

    /// 0.3 and 0.3.0 are the same.
    private var padded: [Int] { numbers + Array(repeating: 0, count: 4 - numbers.count) }

    public static func == (one: Version, other: Version) -> Bool { one.padded == other.padded }
    public static func < (one: Version, other: Version) -> Bool { one.padded.lexicographicallyPrecedes(other.padded) }
    public func hash(into hasher: inout Hasher) { hasher.combine(padded) }
}
