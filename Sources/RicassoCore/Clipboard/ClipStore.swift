import Foundation

public protocol ClipStoring: AnyObject {
    /// The contents of this clip could not be written.
    var onFailure: (Clip.ID) -> Void { get set }

    func loadClips() -> [Clip]
    func save(_ clips: [Clip])
    func save(_ contents: ClipContents, for id: Clip.ID)
    func contents(for id: Clip.ID) -> ClipContents?
    /// The same without making the interface wait.
    func read(_ id: Clip.ID) async -> ClipContents?
    func removeContents(for id: Clip.ID)
}

extension ClipStoring {
    public func read(_ id: Clip.ID) async -> ClipContents? { contents(for: id) }
}

/// Keeps the history in a folder that only this user can read: `index.json` and one file per clip.
///
/// Writing happens on a queue of its own, so a copied 5K screenshot does not make the interface stutter.
public final class ClipFolder: ClipStoring {
    public var onFailure: (Clip.ID) -> Void = { _ in }

    private let folder: URL
    private let queue = DispatchQueue(label: "com.sergeyaik.ricasso.clips", qos: .utility)

    private var index: URL { folder.appending(path: "index.json") }
    private var contentsFolder: URL { folder.appending(path: "contents", directoryHint: .isDirectory) }

    public init(folder: URL) throws {
        self.folder = folder
        let manager = FileManager.default
        try manager.createDirectory(at: contentsFolder, withIntermediateDirectories: true)
        // Clips can hold anything: closed to other accounts and left out of backups.
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = folder
        try? excluded.setResourceValues(values)
    }

    public func loadClips() -> [Clip] {
        queue.sync { [index, contentsFolder] in
            let files = (try? FileManager.default.contentsOfDirectory(at: contentsFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            guard let data = try? Data(contentsOf: index) else { return Self.recover(from: files) }
            // Clip by clip: one that a newer version has written must not take all the others with it.
            guard let list = try? JSONDecoder().decode([Lossy].self, from: data) else { return Self.recover(from: files) }
            let clips = list.compactMap(\.clip)
            let known = Set(clips.map(\.id.uuidString))
            // Left over when the app was killed between two writes.
            for file in files where !known.contains(file.deletingPathExtension().lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
            let present = Set(files.map { $0.deletingPathExtension().lastPathComponent })
            return clips.filter { present.contains($0.id.uuidString) }
        }
    }

    private nonisolated struct Lossy: Decodable {
        let clip: Clip?

        init(from decoder: any Decoder) { clip = try? Clip(from: decoder) }
    }

    /// The index is lost or damaged, the contents are still there. Only the pins and the names of the apps are gone.
    private nonisolated static func recover(from files: [URL]) -> [Clip] {
        files.compactMap { file -> Clip? in
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), let contents = load(file) else { return nil }
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return ClipRules.makeClip(from: contents, source: nil, at: date ?? .now, id: id)
        }
        .sorted { $0.copiedAt > $1.copiedAt }
    }

    public func save(_ clips: [Clip]) {
        queue.async { [index] in
            guard let data = try? JSONEncoder().encode(clips) else { return }
            _ = Self.write(data, to: index)
        }
    }

    public func save(_ contents: ClipContents, for id: Clip.ID) {
        let file = file(for: id)
        queue.async { [weak self] in
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            if let data = try? encoder.encode(contents), Self.write(data, to: file) { return }
            Task { @MainActor in self?.onFailure(id) }
        }
    }

    public func contents(for id: Clip.ID) -> ClipContents? {
        let file = file(for: id)
        return queue.sync { Self.load(file) }
    }

    public func read(_ id: Clip.ID) async -> ClipContents? {
        let file = file(for: id)
        return await withCheckedContinuation { continuation in queue.async { continuation.resume(returning: Self.load(file)) } }
    }

    private nonisolated static func load(_ file: URL) -> ClipContents? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? PropertyListDecoder().decode(ClipContents.self, from: data)
    }

    public func removeContents(for id: Clip.ID) {
        let file = file(for: id)
        queue.async { try? FileManager.default.removeItem(at: file) }
    }

    /// Waits for everything queued so far.
    public func flush() {
        queue.sync {}
    }

    private func file(for id: Clip.ID) -> URL {
        contentsFolder.appending(path: "\(id.uuidString).plist")
    }

    private nonisolated static func write(_ data: Data, to file: URL) -> Bool {
        do {
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return true
        } catch {
            return false
        }
    }
}
