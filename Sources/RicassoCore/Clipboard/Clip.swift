import CryptoKit
import Foundation

/// One thing that was copied. The contents live separately, in `ClipContents`: they can be large and are only needed
/// when the clip is pasted.
public nonisolated struct Clip: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case text, link, color, image, files
        /// Something only its own app understands: a layer from Figma, a shape from Keynote.
        case object

        /// Kinds worth looking for on their own. Objects are few and turn up among the rest.
        public static let filters: [Kind] = [.text, .link, .color, .image, .files]
    }

    public let id: UUID
    public var kind: Kind
    /// What the clip is shown and found by: the text itself, the address, the file names, the color code.
    public var text: String
    public var source: AppReference?
    public var copiedAt: Date
    public var isPinned: Bool
    /// The same contents copied again have the same fingerprint.
    public var fingerprint: String
    public var byteCount: Int

    /// Longer texts are cut for the list and the search. Pasting always gives the whole text back.
    public static let textLimit = 4000

    public init(
        id: UUID = UUID(), kind: Kind, text: String, source: AppReference? = nil, copiedAt: Date = .now,
        isPinned: Bool = false, fingerprint: String, byteCount: Int
    ) {
        self.id = id
        self.kind = kind
        self.text = String(text.prefix(Self.textLimit))
        self.source = source
        self.copiedAt = copiedAt
        self.isPinned = isPinned
        self.fingerprint = fingerprint
        self.byteCount = byteCount
    }
}

/// Everything the source app put on the pasteboard, type by type.
///
/// Kept whole on purpose: a layer copied in Figma or a cell copied in Numbers only survives a trip through the history
/// together with the app's own private types.
public nonisolated struct ClipContents: Equatable, Codable, Sendable {
    /// The order matters: apps list the richest version first, and some readers take the first one they understand.
    public struct Representation: Equatable, Codable, Sendable {
        public var type: String
        public var data: Data

        public init(type: String, data: Data) {
            self.type = type
            self.data = data
        }
    }

    public struct Item: Equatable, Codable, Sendable {
        public var representations: [Representation]

        public init(_ representations: [Representation]) {
            self.representations = representations
        }

        public subscript(type: String) -> Data? { representations.first { $0.type == type }?.data }
    }

    public var items: [Item]

    public init(items: [Item]) {
        self.items = items
    }

    public init(_ type: String, _ data: Data) {
        items = [Item([Representation(type: type, data: data)])]
    }

    public init(text: String) {
        self.init(PasteboardType.text, Data(text.utf8))
    }

    public init(files: [URL]) {
        items = files.map { Item([Representation(type: PasteboardType.fileURL, data: $0.dataRepresentation)]) }
    }

    public var byteCount: Int {
        items.reduce(0) { $0 + $1.representations.reduce(0) { $0 + $1.data.count } }
    }

    public var plainText: String? {
        let lines = items.compactMap { $0[PasteboardType.text].flatMap { String(data: $0, encoding: .utf8) } }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    public var fileURLs: [URL] {
        items.compactMap { $0[PasteboardType.fileURL].flatMap { URL(dataRepresentation: $0, relativeTo: nil) } }
    }

    /// An address without any text next to it, as some apps copy links.
    public var address: String? {
        items.lazy.compactMap { $0[PasteboardType.url].flatMap { String(data: $0, encoding: .utf8) } }.first
    }

    public var imageData: Data? {
        for type in PasteboardType.images {
            if let data = items.lazy.compactMap({ $0[type] }).first { return data }
        }
        return nil
    }

    /// The same words without fonts, colors and links.
    public var withoutFormatting: ClipContents? {
        plainText.map(ClipContents.init(text:))
    }

    /// Two copies are the same only if everything a person could tell apart is the same: two layers from Figma can carry
    /// the same words, two files the same name.
    var fingerprint: String {
        var hash = SHA256()
        let all = items.flatMap(\.representations)
        let known = all.filter { PasteboardType.common.contains($0.type) }
        // Private types often carry a timestamp and would make every copy unique. They count only when there is nothing else.
        for representation in known.isEmpty ? all : known {
            hash.update(data: Data(representation.type.utf8))
            hash.update(data: representation.data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

public nonisolated enum PasteboardType {
    public static let text = "public.utf8-plain-text"
    public static let html = "public.html"
    public static let rtf = "public.rtf"
    public static let png = "public.png"
    public static let tiff = "public.tiff"
    public static let jpeg = "public.jpeg"
    public static let heic = "public.heic"
    public static let fileURL = "public.file-url"
    public static let url = "public.url"
    public static let color = "com.apple.cocoa.pasteboard.color"
    public static let images = [png, jpeg, heic, tiff]
    /// Types that mean the same in every app.
    static let common: Set<String> = [text, html, rtf, png, tiff, jpeg, heic, fileURL, url, color, "com.adobe.pdf", "public.svg-image"]

    /// Put on everything Ricasso itself writes, so that the history does not collect its own work.
    public static let ownMark = "com.sergeyaik.ricasso.own"

    /// Password managers and text expanders mark what must not be remembered: http://nspasteboard.org
    static let doNotRemember: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "com.typeit4me.clipping",
        "de.petermaurer.TransientPasteboardType",
        "Pasteboard generator type",
        "net.antelle.keeweb",
        // Copied on an iPhone nearby. Reading it here makes macOS fetch it and show a "Pasting from iPhone" window,
        // although nobody asked to paste anything.
        "com.apple.is-remote-clipboard",
    ]
}
