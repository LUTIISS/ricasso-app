import AppKit
import RicassoCore
import RicassoUI
import SwiftUI

/// The panel, under the menu bar icon or in the middle of the screen.
final class PanelWindow {
    enum Place: Equatable {
        case under(NSRect)
        /// Of this part of the screen. Not "of the screen with the pointer": the pointer moves on while the panel is open.
        case middle(NSRect)
    }

    private let panel: FloatingPanel
    private let dropdown = Dropdown()
    private let findPlace: () -> Place?
    private let onVisibility: (Bool) -> Void
    /// Brings everything on the panel up to date. Before it opens, or it would change its size in front of the user.
    private let prepare: () -> Void
    private var outsideClicks: Any?
    private var closedAt = Date.distantPast
    /// Kept while the panel is open, so that it grows and shrinks where it was opened.
    private var place: Place?

    init(model: AppModel, place findPlace: @escaping () -> Place?, prepare: @escaping () -> Void, onVisibility: @escaping (Bool) -> Void) {
        // The view needs the window and the window needs the view.
        let relay = Relay()
        // A question or a warning makes the panel taller. The window follows after the layout that is under way.
        panel = FloatingPanel(content: PanelView(model: model, dropdown: dropdown, onResize: { DispatchQueue.main.async { relay.perform() } }))
        panel.title = "Ricasso"
        self.findPlace = findPlace
        self.prepare = prepare
        self.onVisibility = onVisibility
        panel.onCancel = { [weak self] in self?.close() }
        relay.perform = { [weak self] in self?.fit() }
    }

    private final class Relay {
        var perform: () -> Void = {}
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        // The click on the icon that closes the panel arrives twice: as a click outside, and as a click on the icon.
        if isVisible || Date.now.timeIntervalSince(closedAt) < 0.2 { close() } else { open() }
    }

    func open() {
        guard !isVisible else { return }
        place = findPlace()
        prepare()
        if let frame = wantedFrame { panel.setFrame(frame, display: true) }
        panel.appear()
        // macOS gives the keyboard to the first control, with a frame around it. Nobody has asked for one: Tab will.
        panel.makeFirstResponder(nil)
        onVisibility(true)
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() }
    }

    func close() {
        guard isVisible else { return }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        closedAt = .now
        dropdown.close()
        panel.disappear()
        onVisibility(false)
    }

    /// Keeps the upper edge in place when the panel grows or shrinks.
    func fit() {
        guard isVisible, let frame = wantedFrame, frame != panel.frame else { return }
        panel.move(to: frame)
    }

    private var wantedFrame: NSRect? {
        let size = panel.fittingContentSize
        switch place {
        case .under(let icon):
            let screen = NSScreen.screens.first { $0.frame.intersects(icon) } ?? .current
            return screen.map { Self.frame(size: size, under: icon, in: $0.visibleFrame) }
        case .middle(let area): return Self.frame(size: size, inMiddleOf: area)
        case nil: return nil
        }
    }

    /// A little above the middle, where the eyes are. A growing panel keeps its upper edge.
    static func frame(size: NSSize, inMiddleOf area: NSRect) -> NSRect {
        let top = area.maxY - max((area.height - 430) * 0.38, 0)
        return NSRect(x: (area.midX - size.width / 2).rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
    }

    static func frame(size: NSSize, under anchor: NSRect, in area: NSRect) -> NSRect {
        let margin: CGFloat = 8
        let centered = anchor.midX - size.width / 2
        let x = max(min(centered, area.maxX - size.width - margin), area.minX + margin)
        let top = min(anchor.minY, area.maxY) - 6
        return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }
}

/// The clipboard history, in the upper part of the screen like Spotlight.
final class HistoryWindow {
    private let panel: FloatingPanel
    private let browser: HistoryBrowser
    private let onPaste: (Clip, Bool) -> Void
    private var outsideClicks: Any?

    init(
        browser: HistoryBrowser, history: ClipHistory, thumbnails: ClipThumbnails, contents: @escaping (Clip) -> ClipContents?,
        onPaste: @escaping (Clip, Bool) -> Void
    ) {
        self.browser = browser
        self.onPaste = onPaste
        // The view needs the window and the window needs the view.
        let relay = Relay()
        panel = FloatingPanel(content: HistoryContent(browser: browser, history: history, thumbnails: thumbnails, contents: contents, perform: { relay.perform($0) }))
        panel.title = L("История буфера", "Clipboard history")
        relay.perform = { [weak self] in self?.perform($0) }
        panel.onCancel = { [weak self] in self?.close() }
        panel.onKey = { [weak self] event in self?.handle(event) ?? false }
    }

    /// Reads the state of the history inside a view, so that the window follows it.
    private struct HistoryContent: View {
        let browser: HistoryBrowser
        let history: ClipHistory
        let thumbnails: ClipThumbnails
        let contents: (Clip) -> ClipContents?
        let perform: (HistoryBrowser.Action) -> Void

        var body: some View {
            HistoryView(browser: browser, intake: history.intake, thumbnails: thumbnails, contents: contents, perform: perform)
        }
    }

    private final class Relay {
        var perform: (HistoryBrowser.Action) -> Void = { _ in }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        if isVisible { close() } else { open() }
    }

    func open() {
        guard !isVisible else { return }
        browser.open()
        let size = HistoryView.size
        if let area = NSScreen.current?.visibleFrame {
            panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.maxY - size.height - area.height * 0.18, width: size.width, height: size.height), display: true)
        }
        panel.appear()
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() }
    }

    func close() {
        guard isVisible else { return }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        panel.disappear()
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let key = HistoryBrowser.Key(keyCode: event.keyCode, flags: event.modifierFlags) else { return false }
        if key == .remove {
            // In a text field this key clears the line, and there is no way back for a removed clip.
            if !browser.query.isEmpty { return false }
            if event.isARepeat { return true }
        }
        if let action = browser.handle(key) { perform(action) }
        return true
    }

    private func perform(_ action: HistoryBrowser.Action) {
        close()
        if case .paste(let clip, let plain) = action { onPaste(clip, plain) }
    }
}

/// Messages at the bottom of the screen. They never take a click or the keyboard.
final class NoticeWindow {
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(_ notice: Notice) {
        hiding?.cancel()
        panel?.orderOut(nil)

        let hosting = NSHostingView(rootView: NoticeView(notice: notice))
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        // Otherwise a message would bring back all the windows of an app that was hidden with Command-H.
        panel.canHide = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if let area = NSScreen.current?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.minY + 88))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: [notice.title, notice.detail].compactMap(\.self).joined(separator: ". "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])

        // Longer messages need longer to read.
        let seconds = 1.4 + Double(notice.detail?.count ?? 0) * 0.025
        hiding = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                panel.animator().alphaValue = 0
            }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }
}
