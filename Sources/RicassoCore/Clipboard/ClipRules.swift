import Foundation
import ImageIO

/// Decides what is worth remembering and what kind of thing it is.
public nonisolated enum ClipRules {
    /// Bigger copies stay on the pasteboard but not in the history.
    public static let byteLimit = 40_000_000

    /// Looks only at the type names, so a password is turned away before its text is ever read.
    public static func mayRemember(types: [String], source: AppReference?, ignoredApps: Set<String>) -> Bool {
        guard !types.isEmpty else { return false }
        if types.contains(PasteboardType.ownMark) { return false }
        if types.contains(where: PasteboardType.doNotRemember.contains) { return false }
        if let source, ignoredApps.contains(source.bundleID) { return false }
        return true
    }

    /// `nil` when there is nothing to remember: only spaces, or too much.
    public static func makeClip(from contents: ClipContents, source: AppReference?, at date: Date, id: UUID = UUID()) -> Clip? {
        let byteCount = contents.byteCount
        guard byteCount > 0, byteCount <= byteLimit else { return nil }

        func clip(_ kind: Clip.Kind, _ text: String) -> Clip {
            Clip(id: id, kind: kind, text: text, source: source, copiedAt: date, fingerprint: contents.fingerprint, byteCount: byteCount)
        }

        let files = contents.fileURLs
        if !files.isEmpty {
            return clip(.files, files.map(\.lastPathComponent).joined(separator: "\n"))
        }
        if let text = contents.plainText {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let color = ColorCode(trimmed) { return clip(.color, color.hex) }
                return clip(isLink(trimmed) ? .link : .text, text)
            }
        }
        if let data = contents.imageData { return clip(.image, imageSize(data) ?? "") }
        if let address = contents.address { return clip(.link, address) }
        // An empty text next to it, or nothing readable at all. The source app will understand it, we only carry it.
        let hasMore = contents.items.contains { $0.representations.contains { $0.type != PasteboardType.text && !$0.data.isEmpty } }
        return hasMore ? clip(.object, source?.name ?? "") : nil
    }

    /// `1280 × 720`. Pictures have no name, and their size is what tells them apart. Read from the first bytes, nothing is decoded.
    static func imageSize(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(width) × \(height)"
    }

    static func isLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "http" || scheme == "https" { return url.host()?.isEmpty == false }
        return scheme == "mailto"
    }
}

/// A color written the way designers and stylesheets write it: `#5F6744`, `#abc`, `rgb(95, 103, 68)`.
public nonisolated struct ColorCode: Equatable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8
    public let alpha: Double

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init?(_ text: String) {
        if text.hasPrefix("#") {
            self.init(hexDigits: text.dropFirst())
        } else {
            self.init(function: text)
        }
    }

    private init?(hexDigits: Substring) {
        // Full-width digits count as hexadecimal for Swift, but not as numbers.
        guard hexDigits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        let digits: [UInt8]
        switch hexDigits.count {
        case 3, 4: digits = hexDigits.compactMap { UInt8("\($0)\($0)", radix: 16) }
        case 6, 8:
            let all = Array(hexDigits)
            digits = stride(from: 0, to: all.count, by: 2).compactMap { UInt8(String(all[$0...($0 + 1)]), radix: 16) }
        default: return nil
        }
        self.init(red: digits[0], green: digits[1], blue: digits[2], alpha: digits.count == 4 ? Double(digits[3]) / 255 : 1)
    }

    private init?(function text: String) {
        let lower = text.lowercased()
        guard lower.hasPrefix("rgb"), lower.hasSuffix(")"), let open = lower.firstIndex(of: "(") else { return nil }
        guard ["rgb", "rgba"].contains(String(lower[..<open])) else { return nil }
        let parts = lower[lower.index(after: open)...].dropLast()
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" })
        guard parts.count == 3 || parts.count == 4 else { return nil }
        let channels = parts.prefix(3).compactMap { UInt8($0) }
        guard channels.count == 3 else { return nil }
        let alpha = parts.count == 4 ? Double(parts[3]) : 1
        guard let alpha, (0...1).contains(alpha) else { return nil }
        self.init(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
    }

    public var function: String {
        let channels = "\(red), \(green), \(blue)"
        return alpha < 1 ? "rgba(\(channels), \(String(format: "%.2f", alpha)))" : "rgb(\(channels))"
    }

    public var hex: String {
        let base = String(format: "#%02X%02X%02X", red, green, blue)
        return alpha < 1 ? base + String(format: "%02X", Int((alpha * 255).rounded())) : base
    }
}
