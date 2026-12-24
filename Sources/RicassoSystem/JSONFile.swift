import Foundation

/// A list of records on the disk, for example a diary with a line a day.
public struct JSONFile<Line: Codable> {
    private let url: URL

    public init(_ url: URL) { self.url = url }

    /// Line by line: one that cannot be read must not take all the others with it. A file that is no list at all is put aside
    /// and not written over.
    public func load() -> [Line] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let lines = try? JSONDecoder().decode([Lossy].self, from: data) { return lines.compactMap(\.line) }
        let aside = url.appendingPathExtension("broken")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: url, to: aside)
        Journal.trouble("could not read \(url.lastPathComponent), it is kept as \(aside.lastPathComponent)")
        return []
    }

    public func save(_ lines: [Line]) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(lines).write(to: url, options: .atomic)
        } catch {
            Journal.trouble("could not write \(url.lastPathComponent): \(error)")
        }
    }

    private struct Lossy: Decodable {
        let line: Line?

        init(from decoder: any Decoder) throws { line = try? Line(from: decoder) }
    }
}
