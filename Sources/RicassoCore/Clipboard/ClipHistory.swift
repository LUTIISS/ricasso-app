import Foundation
import Observation

/// The clipboard history: what was copied, newest first.
@Observable
public final class ClipHistory {
    public private(set) var clips: [Clip]
    public enum Intake: Sendable {
        case open
        /// macOS does not let the app see what is copied.
        case blocked
        /// Switched off in settings.
        case paused
    }

    /// Whether new copies arrive. Set by the app, shown by the panel: an empty history without a reason looks broken.
    public var intake = Intake.open
    /// A copy could not be written to the disk and is not in the history any more.
    @ObservationIgnored public var onLoss: () -> Void = {}

    /// Pinned clips do not count and never expire.
    public var countLimit: Int {
        didSet { trim() }
    }
    public var ageLimit: TimeInterval? {
        didSet { trim() }
    }
    /// For everything together. Two hundred screenshots of a big display would fill the disk otherwise.
    public let byteLimit: Int
    /// Rebuilt when the layouts of this Mac are read.
    @ObservationIgnored public var layout: KeyboardLayout = .standard

    @ObservationIgnored private let store: any ClipStoring
    @ObservationIgnored private let now: () -> Date
    /// Lowercased texts for the search, so that every keystroke does not fold them all again. Kept as bytes: comparing
    /// characters took a fifth of a second per keystroke in a full history.
    @ObservationIgnored private var haystacks: [Clip.ID: [UInt8]] = [:]

    public init(
        store: any ClipStoring, countLimit: Int = 200, ageLimit: TimeInterval? = 30 * 86_400, byteLimit: Int = 1_000_000_000,
        now: @escaping () -> Date = { .now }
    ) {
        self.store = store
        self.countLimit = countLimit
        self.ageLimit = ageLimit
        self.byteLimit = byteLimit
        self.now = now
        clips = store.loadClips()
        store.onFailure = { [weak self] id in
            self?.remove(id)
            self?.onLoss()
        }
        trim()
    }

    public var pinned: [Clip] { clips.filter(\.isPinned) }

    // MARK: Changing

    /// Remembers what was copied. The same thing copied again moves to the top instead of appearing twice.
    @discardableResult
    public func add(_ contents: ClipContents, source: AppReference?) -> Clip? {
        guard let clip = ClipRules.makeClip(from: contents, source: source, at: now()) else { return nil }
        if let index = clips.firstIndex(where: { $0.fingerprint == clip.fingerprint }) {
            // The contents are on the disk already. Only the place, the time and the source change.
            var known = clips.remove(at: index)
            known.copiedAt = clip.copiedAt
            known.source = clip.source ?? known.source
            haystacks[known.id] = nil
            clips.insert(known, at: 0)
            saveIndex()
            return known
        }
        clips.insert(clip, at: 0)
        store.save(contents, for: clip.id)
        trim()
        saveIndex()
        return clip
    }

    /// A clip that was just used is likely to be needed again.
    public func moveToTop(_ id: Clip.ID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        var clip = clips.remove(at: index)
        clip.copiedAt = now()
        clips.insert(clip, at: 0)
        saveIndex()
    }

    public func togglePin(_ id: Clip.ID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        clips[index].isPinned.toggle()
        // An unpinned clip starts a new life. By its old date it would be cleaned away in the same second.
        if !clips[index].isPinned { moveToTop(id) }
        trim()
        saveIndex()
    }

    public func remove(_ id: Clip.ID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        forget(clips.remove(at: index))
        saveIndex()
    }

    /// Clears everything except pinned clips.
    public func clear() {
        clips.filter { !$0.isPinned }.forEach(forget)
        clips.removeAll { !$0.isPinned }
        saveIndex()
    }

    public func contents(of id: Clip.ID) -> ClipContents? {
        store.contents(for: id)
    }

    /// For pictures: they are large, and nobody waits for them with a finger on the key.
    public func read(_ id: Clip.ID) async -> ClipContents? { await store.read(id) }

    /// Old clips leave on their own: called after every change and once in a while by the app.
    public func trim() {
        let oldest = ageLimit.map { now().addingTimeInterval(-$0) }
        var kept = 0
        var bytes = 0
        var gone: [Clip] = []
        clips.removeAll { clip in
            if clip.isPinned { return false }
            let isOld = oldest.map { clip.copiedAt < $0 } ?? false
            // The newest one stays, however large: it was copied to be used.
            guard isOld || kept >= countLimit || (kept > 0 && bytes + clip.byteCount > byteLimit) else {
                kept += 1
                bytes += clip.byteCount
                return false
            }
            gone.append(clip)
            return true
        }
        guard !gone.isEmpty else { return }
        gone.forEach(forget)
        saveIndex()
    }

    private func forget(_ clip: Clip) {
        haystacks[clip.id] = nil
        store.removeContents(for: clip.id)
    }

    private func saveIndex() {
        store.save(clips)
    }

    // MARK: Search

    /// Every word of the query has to be found. The wrong keyboard layout is forgiven: `ghbdtn` finds «привет».
    /// Pinned clips come first when nothing is typed yet.
    public func search(_ query: String, kind: Clip.Kind? = nil) -> [Clip] {
        let candidates = kind.map { kind in clips.filter { $0.kind == kind } } ?? clips
        let typed = Self.fold(query)
        guard !typed.isEmpty else {
            return candidates.filter(\.isPinned) + candidates.filter { !$0.isPinned }
        }
        let variants = Set([typed, Self.fold(layout.convert(query, to: .cyrillic)), Self.fold(layout.convert(query, to: .latin))])
            .map { $0.split(separator: " ").map { Array($0.utf8) } }
        return candidates.filter { clip in
            let haystack = haystack(for: clip)
            return variants.contains { words in words.allSatisfy { Self.contains(haystack, $0) } }
        }
    }

    private func haystack(for clip: Clip) -> [UInt8] {
        if let known = haystacks[clip.id] { return known }
        let folded = Array(Self.fold([clip.text, clip.source?.name ?? "", clip.kind.searchWords].joined(separator: " ")).utf8)
        haystacks[clip.id] = folded
        return folded
    }

    private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        haystack.withUnsafeBytes { haystack in
            needle.withUnsafeBytes { needle in
                memmem(haystack.baseAddress, haystack.count, needle.baseAddress, needle.count) != nil
            }
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "ru_RU"))
            .replacingOccurrences(of: "ё", with: "е")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Clip.Kind {
    public var title: String {
        switch self {
        case .text: L("Текст", "Text")
        case .link: L("Ссылки", "Links")
        case .color: L("Цвета", "Colors")
        case .image: L("Картинки", "Pictures")
        case .files: L("Файлы", "Files")
        case .object: L("Объекты", "Objects")
        }
    }

    /// Typing «картинка» finds pictures, even though a picture has no text of its own.
    var searchWords: String {
        switch self {
        case .text: ""
        case .link: "ссылка link"
        case .color: "цвет color"
        case .image: "картинка изображение image"
        case .files: "файл file"
        case .object: "объект слой фигура object"
        }
    }
}
