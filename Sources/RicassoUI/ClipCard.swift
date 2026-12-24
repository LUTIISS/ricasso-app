import AppKit
import ImageIO
import Observation
import RicassoCore
import SwiftUI

/// Pictures of copied images. Reading and decoding a 5K screenshot takes a while, so both happen away from the interface.
///
/// They are kept here and not in an `NSCache`. macOS empties those when memory is short, and a picture that is thrown away
/// while it is on the screen is asked for again at once: the list flickered, and the processor never came to rest.
public final class ClipThumbnails {
    enum Size: CaseIterable {
        /// For a card on the panel and a row of the list, for the large preview.
        case small, large

        var pixels: Int { self == .small ? 320 : 1000 }
        /// Far more than fits on a screen. All of them together take about thirty megabytes.
        var limit: Int { self == .small ? 80 : 4 }
    }

    /// Every view watches only its own picture.
    @Observable final class Picture {
        fileprivate(set) var image: NSImage?
        /// It cannot be read, and asking again would not help.
        fileprivate(set) var isUnreadable = false
    }

    private struct Key: Hashable {
        let id: Clip.ID
        let size: Size
    }

    private let history: ClipHistory
    private var pictures: [Key: Picture] = [:]
    /// The one asked for last is at the end.
    private var order: [Size: [Key]] = [:]

    public init(history: ClipHistory) { self.history = history }

    func picture(of clip: Clip, _ size: Size) -> Picture {
        let key = Key(id: clip.id, size: size)
        order[size, default: []].removeAll { $0 == key }
        order[size, default: []].append(key)
        if let picture = pictures[key] { return picture }
        let picture = Picture()
        pictures[key] = picture
        if let line = order[size], line.count > size.limit {
            pictures[line[0]] = nil
            order[size]?.removeFirst()
        }
        Task { [history] in
            let image = await Self.shrink(history.read(clip.id)?.imageData, to: size.pixels)
            if let image { picture.image = NSImage(cgImage: image, size: .zero) } else { picture.isUnreadable = true }
        }
        return picture
    }

    @concurrent private nonisolated static func shrink(_ data: Data?, to pixels: Int) async -> CGImage? {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            // Decoded right here, and not at the first drawing on the main thread.
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension ColorCode {
    var color: Color { Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, opacity: alpha) }

    /// Black or white, whichever reads better on this color.
    var readableInk: Color {
        func linear(_ channel: UInt8) -> Double {
            let value = Double(channel) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return luminance > 0.179 ? .black : .white
    }
}

/// What a clip looks like in a small space.
struct ClipFace: View {
    let clip: Clip
    let thumbnails: ClipThumbnails
    /// Only the picture, without words: the row next to it says the rest.
    var isBadge = false

    var body: some View {
        switch clip.kind {
        case .files where isBadge: fileIcon.frame(width: 24, height: 24)
        case .object where isBadge: objectIcon.font(.system(size: 14))
        case .object:
            VStack(alignment: .leading, spacing: 6) {
                objectIcon.font(.system(size: 15, weight: .medium))
                Text(clip.name).font(.system(size: 11)).foregroundStyle(Theme.ink).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(8)
        case .text:
            Text(clip.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 11))
                .foregroundStyle(Theme.ink)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(8)
        case .link:
            VStack(alignment: .leading, spacing: 2) {
                Text(LinkParts(clip.text).host).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(LinkParts(clip.text).path).font(.system(size: 10.5)).foregroundStyle(Theme.inkMuted).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(8)
        case .color:
            let code = ColorCode(clip.text)
            Text(clip.text)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(code?.readableInk ?? Theme.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(8)
                .background(code?.color ?? Theme.key)
        case .image:
            let picture = thumbnails.picture(of: clip, .small)
            if let image = picture.image {
                Color.clear.overlay { Image(nsImage: image).resizable().interpolation(.high).scaledToFill() }.clipped()
            } else {
                // An empty place while it is on its way: a symbol that is there for a blink would look like a flash.
                Image(systemName: "photo").foregroundStyle(Theme.inkMuted).opacity(picture.isUnreadable ? 1 : 0).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .files:
            let names = clip.text.split(separator: "\n")
            VStack(alignment: .leading, spacing: 4) {
                fileIcon.frame(width: 20, height: 20)
                Text(names.count > 1 ? L("\(names[0]) и ещё \(names.count - 1)", "\(names[0]) and \(names.count - 1) more") : String(names.first ?? ""))
                    .font(.system(size: 11)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(8)
        }
    }

    private var objectIcon: some View {
        Image(systemName: "square.on.square.dashed").foregroundStyle(Theme.inkMuted)
    }

    private var fileIcon: some View {
        let name = clip.text.prefix { $0 != "\n" }
        return Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: (String(name) as NSString).pathExtension) ?? .item)).resizable()
    }
}

struct LinkParts {
    let host: String
    let path: String

    init(_ text: String) {
        let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
        // A mail address has no host: all of it is the name.
        guard let host = url?.host() else {
            self.host = text.replacingOccurrences(of: "mailto:", with: "")
            path = ""
            return
        }
        self.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = (url?.path(percentEncoded: false) ?? "") + (url?.query(percentEncoded: false).map { "?" + $0 } ?? "")
        self.path = path == "/" ? "" : path
    }
}

extension Clip {
    /// Of a thing that has no words of its own.
    var name: String {
        switch kind {
        case .image: L("Картинка", "Picture") + (text.contains("×") ? " " + text : "")
        // Up to 24 December 2026 the whole phrase was stored, now it is only the app.
        case .object: source.map { L("Объект из \($0.name)", "Object from \($0.name)") } ?? L("Объект", "Object")
        default: text
        }
    }

    /// For VoiceOver and tooltips.
    var spoken: String {
        switch kind {
        case .image, .object: name
        case .files: L("Файлы: ", "Files: ") + text.replacingOccurrences(of: "\n", with: ", ")
        case .color: L("Цвет \(text)", "Color \(text)")
        case .link: L("Ссылка \(text)", "Link \(text)")
        case .text: String(text.prefix(120))
        }
    }
}
