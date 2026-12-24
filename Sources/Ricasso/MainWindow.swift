import AppKit
import RicassoCore
import RicassoUI
import SwiftUI

/// The window with all the pages. While it is open, Ricasso is in the Dock and in Command-Tab like any other app; when it
/// closes, only the icon in the menu bar is left.
final class MainWindow: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let settings: SettingsActions
    private let navigation = Navigation()
    /// The window was opened, closed, covered, minimized, or came back.
    private let onChange: () -> Void
    private var window: NSWindow?
    /// Where the person was before the window opened, and goes back to when it closes.
    private var previousApp: NSRunningApplication?

    init(model: AppModel, settings: SettingsActions, onChange: @escaping () -> Void) {
        self.model = model
        self.settings = settings
        self.onChange = onChange
    }

    /// Also when it is minimized.
    var isOpen: Bool { window != nil }
    /// At least a corner of it can be seen.
    var isSeen: Bool { window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false }
    /// The person works in it right now.
    var isInFront: Bool { window?.isKeyWindow ?? false }
    /// The page the person is looking at, if any.
    var pageInFront: Page? { isInFront ? navigation.page : nil }

    /// `nil` opens the page where the window was left.
    func open(_ page: Page? = nil) {
        if let page { navigation.page = page }
        if let front = NSWorkspace.shared.frontmostApplication, front != .current { previousApp = front }
        let isNew = window == nil
        let window = window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // As with the panel: no frame around the first control before Tab has been pressed.
        if isNew { window.makeFirstResponder(nil) }
        // macOS may refuse to activate an app that was not clicked. The window has to be seen all the same.
        window.orderFrontRegardless()
        onChange()
    }

    /// For the icon and the shortcut: brings the window to the front, or puts it away when it is there already.
    func toggle() {
        if isInFront { window?.performClose(nil) } else { open() }
    }

    func windowWillClose(_ notification: Notification) {
        // Without the view its graphs and lists do not run for nobody.
        window?.contentView = nil
        window = nil
        onChange()
        returnFocus()
        NSApp.setActivationPolicy(.accessory)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { onChange() }

    /// An app without a window would keep the keyboard for itself, and typing would go nowhere.
    private func returnFocus() {
        defer { previousApp = nil }
        guard NSApp.isActive, let previousApp, !previousApp.isTerminated else { return }
        NSApp.yieldActivation(to: previousApp)
        previousApp.activate(from: .current)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: MainView.size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Ricasso"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.delegate = self
        let hosting = NSHostingView(rootView: MainView(model: model, settings: settings, navigation: navigation))
        hosting.sizingOptions = [.minSize]
        window.contentView = hosting
        window.contentMinSize = MainView.smallest
        window.center()
        window.setFrameAutosaveName("main")
        return window
    }
}
