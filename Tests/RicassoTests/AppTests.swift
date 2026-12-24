import AppKit
@testable import Ricasso
import RicassoCore
import ServiceManagement
import Testing

@Suite struct PanelPlaceTests {
    let screen = NSRect(x: 0, y: 0, width: 1512, height: 950)
    let size = NSSize(width: 684, height: 470)

    @Test func `the panel hangs under its icon, centered`() {
        let icon = NSRect(x: 700, y: 950, width: 24, height: 32)
        let frame = PanelWindow.frame(size: size, under: icon, in: screen)
        #expect(frame.midX == icon.midX)
        #expect(frame.maxY == 944)
    }

    @Test func `at the edge of the screen the panel stays whole`() {
        #expect(PanelWindow.frame(size: size, under: NSRect(x: 1480, y: 950, width: 24, height: 32), in: screen).maxX == 1504)
        #expect(PanelWindow.frame(size: size, under: NSRect(x: 4, y: 950, width: 24, height: 32), in: screen).minX == 8)
    }

    @Test func `in the middle of the screen the panel is centered and a little above the middle`() {
        let frame = PanelWindow.frame(size: size, inMiddleOf: screen)
        #expect(frame.midX == screen.midX)
        #expect(frame.midY > screen.midY)
        #expect(screen.contains(frame))
        // A warning makes the panel taller. It grows downwards.
        #expect(PanelWindow.frame(size: NSSize(width: 684, height: 520), inMiddleOf: screen).maxY == frame.maxY)
    }

    @Test func `on a second display the panel opens on that display`() {
        let left = NSRect(x: -2560, y: 200, width: 2560, height: 1400)
        let frame = PanelWindow.frame(size: size, under: NSRect(x: -60, y: 1600, width: 24, height: 24), in: left)
        #expect(left.contains(frame))
    }
}

@Suite struct StatusItemPlaceTests {
    @Test func `on a display the button knows nothing about, the pointer shows where the icon is`() {
        let full = NSRect(x: 1512, y: 0, width: 2560, height: 1440)
        let visible = NSRect(x: 1512, y: 0, width: 2560, height: 1410)
        let anchor = StatusItem.anchor(pointer: NSPoint(x: 3000, y: 1425), width: 24, visible: visible, full: full)
        #expect(anchor == NSRect(x: 2988, y: 1410, width: 24, height: 30))
        #expect(PanelWindow.frame(size: NSSize(width: 684, height: 470), under: anchor, in: visible).midX == 3000)
    }

    @Test func `after a shortcut the panel hangs under the icon of the display where the person works`() {
        let home = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let other = NSRect(x: 1512, y: -200, width: 2560, height: 1440)
        let visible = NSRect(x: 1512, y: -200, width: 2560, height: 1410)
        let copy = StatusItem.copy(of: NSRect(x: 1212, y: 950, width: 24, height: 32), on: home, for: other, visible: visible)
        // 300 points from the right end there as well.
        #expect(copy == NSRect(x: 3772, y: 1210, width: 24, height: 30))
        #expect(visible.contains(PanelWindow.frame(size: NSSize(width: 716, height: 424), under: copy, in: visible)))
    }
}

@Suite struct StatusIconTests {
    func pixels(_ image: NSImage) -> Data? { image.tiffRepresentation }

    @Test func `the menu bar shows the muted microphone and the wakefulness without words`() {
        let states = [(false, false), (true, false), (false, true), (true, true)].map { StatusItem.icon(isAwake: $0.0, isMuted: $0.1) }
        #expect(Set(states.map(pixels)).count == 4)
        #expect(states.allSatisfy { $0.isTemplate && $0.size == states[0].size })
    }
}

@Suite struct OpeningAtLoginTests {
    /// macOS does not find an app that has never asked to be opened at login, and that is every new one.
    @Test func `whoever has not decided about opening at login is asked, and nobody else`() {
        #expect([SMAppService.Status.notFound, .notRegistered].allSatisfy(Desk.isUndecided))
        #expect(![SMAppService.Status.enabled, .requiresApproval].contains(where: Desk.isUndecided))
    }
}

@Suite struct ClipDragTests {
    func types(_ contents: ClipContents) throws -> [String] {
        let clip = try #require(ClipRules.makeClip(from: contents, source: nil, at: .now))
        return ClipDrag.provider(for: clip, contents: contents).registeredTypeIdentifiers
    }

    @Test func `a dragged copy stays what it is`() throws {
        #expect(try types(ClipContents(files: [URL(filePath: "/tmp/a.pdf")])).contains("public.file-url"))
        #expect(try types(ClipContents(PasteboardType.png, Data([1]))) == ["public.png"])
        #expect(try types(ClipContents(text: "https://example.com")).contains("public.url"))
        #expect(try types(ClipContents(text: "Привет")).contains("public.utf8-plain-text"))
    }

    @Test func `a copy whose contents are gone drags nothing, and does not crash`() {
        let clip = Clip(kind: .text, text: "a", fingerprint: "", byteCount: 1)
        #expect(ClipDrag.provider(for: clip, contents: nil).registeredTypeIdentifiers.isEmpty)
    }
}
