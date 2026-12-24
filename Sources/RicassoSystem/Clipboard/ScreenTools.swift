import AppKit
import CoreML
import RicassoCore
import Vision

/// Text from any part of the screen: a video, a picture, a window that does not let its text be selected.
public enum ScreenText {
    public static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }
    public static func ask() { CGRequestScreenCaptureAccess() }

    /// The same crosshair as Command-Shift-4, without the sound of a shutter.
    static let crosshair = ["/usr/sbin/screencapture", "-i", "-x", "-t", "png"]

    /// Lets the user frame a part of the screen. `nil` when it was cancelled with Escape.
    public static func capture() async -> CGImage? { await capture(with: crosshair) }

    static func capture(with tool: [String]) async -> CGImage? {
        let file = FileManager.default.temporaryDirectory.appending(path: "ricasso-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        // Finding the right place takes as long as it takes.
        _ = await Shell.run(tool[0], tool.dropFirst() + [file.path], limit: nil)
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func recognize(_ image: CGImage) async throws -> String {
        do {
            return try await recognize(image, onProcessor: false)
        } catch {
            // On a Mac that is short of memory the neural engine refuses now and then. The processor is slower and always there.
            Journal.trouble("could not read the text, trying again on the processor: \(error)")
            return try await recognize(image, onProcessor: true)
        }
    }

    static func recognize(_ image: CGImage, onProcessor: Bool) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = [Locale.Language(identifier: "ru-RU"), Locale.Language(identifier: "en-US")]
        if onProcessor {
            for (stage, devices) in request.supportedComputeStageDevices {
                let processor = devices.first { if case .cpu = $0 { true } else { false } }
                if let processor { request.setComputeDevice(processor, for: stage) }
            }
        }
        let lines = try await request.perform(on: image)
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

/// The system magnifier: click a pixel, get its color.
public enum ScreenColor {
    public static func pick() async -> ColorCode? {
        let sampler = NSColorSampler()
        let color = await withCheckedContinuation { continuation in
            sampler.show { color in continuation.resume(returning: color.flatMap(code(of:))) }
        }
        return withExtendedLifetime(sampler) { color }
    }

    nonisolated static func code(of color: NSColor) -> ColorCode? {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        let channel = { (value: CGFloat) in UInt8((min(max(value, 0), 1) * 255).rounded()) }
        return ColorCode(red: channel(color.redComponent), green: channel(color.greenComponent), blue: channel(color.blueComponent))
    }
}
