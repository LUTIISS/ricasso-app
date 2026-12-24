import AppKit
@testable import Ricasso
import RicassoCore
import RicassoStandIns
import RicassoUI
import Testing

/// The real panels, with the keyboard in them. The main window is not here: it needs the app in front, and macOS does not put a
/// test there. It is looked at by the workflow `Clean Mac`.
@Suite(.serialized, .enabled(if: Keyboard.isFree, "somebody is typing in this account")) struct FocusTests {
    let scene = StandInScene()

    private func turn(_ seconds: Double = 0.1) { RunLoop.main.run(until: .now + seconds) }

    /// SwiftUI hands out the focus a moment after the window has got the keyboard.
    private func settle() async {
        for _ in 0..<3 {
            turn()
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private func keyWindow() throws -> NSWindow { try #require(NSApplication.shared.windows.first { $0.isVisible && $0.isKeyWindow }) }

    private func pressTab(in window: NSWindow) {
        window.sendEvent(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        )!)
    }

    @Test func `the panel opens without a frame around the first control, and Tab goes there`() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let panel = PanelWindow(model: scene.model, place: { .middle(NSRect(x: 0, y: 0, width: 1400, height: 900)) }, prepare: {}, onVisibility: { _ in })
        defer { panel.close() }
        // Opened again, it is the same.
        for _ in 0..<2 {
            panel.open()
            await settle()
            let window = try keyWindow()
            #expect(window.firstResponder === window)
            pressTab(in: window)
            await settle()
            #expect(window.firstResponder !== window)
            panel.close()
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    @Test func `the history opens with the cursor in its search field`() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let history = HistoryWindow(browser: HistoryBrowser(history: scene.history), history: scene.history, thumbnails: scene.model.thumbnails, contents: { _ in nil }) { _, _ in }
        defer { history.close() }
        for _ in 0..<2 {
            history.open()
            await settle()
            #expect(try keyWindow().firstResponder is NSTextView)
            history.close()
        }
    }
}
