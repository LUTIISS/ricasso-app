import AppKit
import RicassoCore
import RicassoStandIns
@testable import RicassoUI
import SwiftUI
import Testing

@Suite struct ThumbnailTests {
    let store = StandInClips()
    let history: ClipHistory

    init() { history = ClipHistory(store: store) }

    /// A picture that is not the same as the one before it.
    func picture(_ shade: CGFloat) -> ClipContents {
        let image = NSImage(size: NSSize(width: 400, height: 260), flipped: false) { rect in
            NSColor(white: shade, alpha: 1).setFill()
            rect.fill()
            return true
        }
        return ClipContents(PasteboardType.tiff, image.tiffRepresentation!)
    }

    func bench(_ thumbnails: ClipThumbnails) -> Bench {
        Bench(HistoryView(browser: HistoryBrowser(history: history), thumbnails: thumbnails, contents: { _ in nil }, perform: { _ in }))
    }

    @Test func `every picture is read once for the list, and the list then stands still`() async {
        for index in 0..<4 { history.add(picture(CGFloat(index) / 4), source: nil) }
        let bench = bench(ClipThumbnails(history: history))
        for _ in 0..<30 where store.reads < 5 { await bench.settle(0.1) }
        // Four small ones for the list and a large one for the preview.
        #expect(store.reads == 5)
        await bench.settle(0.8)
        #expect(store.reads == 5)
    }

    @Test func `a picture that cannot be shown is not asked for again and again`() async {
        history.add(ClipContents(PasteboardType.png, Data("not a picture".utf8)), source: nil)
        let bench = bench(ClipThumbnails(history: history))
        for _ in 0..<30 where !bench.words.contains(where: { $0.hasPrefix("Показать не получилось") }) { await bench.settle(0.1) }
        #expect(bench.words.contains { $0.hasPrefix("Показать не получилось") })
        await bench.settle(0.4)
        #expect(store.reads == 2)
    }

    @Test func `only so many pictures stay in memory, and the ones in use are among them`() async throws {
        let thumbnails = ClipThumbnails(history: history)
        let limit = ClipThumbnails.Size.large.limit
        for index in 0...limit { history.add(picture(CGFloat(index) / 10), source: nil) }
        let clips = history.clips
        let first = thumbnails.picture(of: clips[0], .large)
        for clip in clips.dropFirst().dropLast() { _ = thumbnails.picture(of: clip, .large) }
        #expect(thumbnails.picture(of: clips[0], .large) === first)
        // One more than fits: the one nobody has asked for the longest goes.
        let second = thumbnails.picture(of: clips[1], .large)
        _ = thumbnails.picture(of: clips[0], .large)
        for clip in clips.dropFirst(2) { _ = thumbnails.picture(of: clip, .large) }
        #expect(thumbnails.picture(of: clips[0], .large) === first)
        #expect(thumbnails.picture(of: clips[1], .large) !== second)
    }

    @Test func `the pictures are as large as they have to be and no larger`() async throws {
        history.add(picture(0.5), source: nil)
        let thumbnails = ClipThumbnails(history: history)
        let small = thumbnails.picture(of: history.clips[0], .small)
        for _ in 0..<100 where small.image == nil { try await Task.sleep(for: .milliseconds(10)) }
        let image = try #require(small.image)
        #expect(image.size.width == 320)
    }
}
