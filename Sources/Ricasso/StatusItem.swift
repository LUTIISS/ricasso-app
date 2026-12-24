import AppKit
import RicassoCore
import RicassoUI

/// The icon in the menu bar. It shows the two things that must be known without opening the panel: the microphone is
/// muted, and the Mac is not going to sleep.
final class StatusItem {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let onClick: () -> Void
    private let makeMenu: () -> NSMenu

    init(onClick: @escaping () -> Void, makeMenu: @escaping () -> NSMenu) {
        self.onClick = onClick
        self.makeMenu = makeMenu
        item.autosaveName = "ricasso"
        guard let button = item.button else { return }
        button.target = self
        button.action = #selector(clicked)
        // On the press, not on the release: menus answer the same way.
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        show(isAwake: false, isMuted: false, words: "Ricasso")
    }

    /// Where the panel hangs. Every display has a menu bar with its own copy of the icon, but the button knows only one
    /// of them, so after a click the pointer tells which copy it was.
    private(set) var anchor: NSRect?

    private func anchorUnderPointer() -> NSRect? {
        let own = item.button?.window?.frame
        let pointer = NSEvent.mouseLocation
        if let own, NSMouseInRect(pointer, own.insetBy(dx: -2, dy: -2), false) { return own }
        // Pressed with the keyboard or by VoiceOver: the pointer is anywhere but in a menu bar.
        guard let screen = NSScreen.current, pointer.y >= screen.visibleFrame.maxY else { return own }
        return Self.anchor(pointer: pointer, width: own?.width ?? 24, visible: screen.visibleFrame, full: screen.frame)
    }

    static func anchor(pointer: NSPoint, width: CGFloat, visible: NSRect, full: NSRect) -> NSRect {
        NSRect(x: pointer.x - width / 2, y: visible.maxY, width: width, height: full.maxY - visible.maxY)
    }

    func highlight(_ isHighlighted: Bool) {
        // The button drops the highlight itself when the click ends, so ours comes a moment later.
        DispatchQueue.main.async { [item] in item.button?.highlight(isHighlighted) }
    }

    func show(isAwake: Bool, isMuted: Bool, words: String) {
        item.button?.image = Self.icon(isAwake: isAwake, isMuted: isMuted)
        item.button?.toolTip = words
        item.button?.setAccessibilityLabel(words)
    }

    static func icon(isAwake: Bool, isMuted: Bool) -> NSImage {
        let size = NSSize(width: 24, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            if isMuted { drawMicrophone(in: rect) } else { drawKnife(in: rect) }
            guard isAwake else { return true }
            // A dot in the corner under the blade, with a gap around it, so that it reads as a separate thing.
            let dot = NSRect(x: rect.width - 6.5, y: 0.5, width: 6, height: 6)
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func drawMicrophone(in rect: NSRect) {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard let symbol = NSImage(systemSymbolName: "mic.slash.fill", accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        symbol.draw(at: NSPoint(x: (rect.width - symbol.size.width) / 2, y: (rect.height - symbol.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
    }

    /// The logo in one color and without its smallest parts: at this size they would only be specks.
    private static func drawKnife(in rect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        // The drawing counts from the upper edge.
        context.translateBy(x: 0, y: rect.height)
        context.scaleBy(x: 1, y: -1)
        let knife = Knife(in: rect.insetBy(dx: 0.5, dy: 0.5), gap: 6, isSimple: true)
        for path in [knife.handle, knife.blade, knife.ricasso, knife.tools] { context.addPath(path.cgPath) }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fillPath()
        context.restoreGState()
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            item.menu = makeMenu()
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            anchor = anchorUnderPointer()
            onClick()
            anchor = nil
        }
    }

    /// Without a click, for example after a shortcut: the copy of the icon on the display where the person is working.
    var likelyAnchor: NSRect? {
        guard let own = item.button?.window?.frame else { return nil }
        guard let here = NSScreen.current, let home = NSScreen.screens.first(where: { $0.frame.intersects(own) }), here != home else { return own }
        return Self.copy(of: own, on: home.frame, for: here.frame, visible: here.visibleFrame)
    }

    /// Every menu bar has the icon at the same distance from its right end.
    static func copy(of own: NSRect, on home: NSRect, for other: NSRect, visible: NSRect) -> NSRect {
        NSRect(x: other.maxX - (home.maxX - own.minX), y: visible.maxY, width: own.width, height: other.maxY - visible.maxY)
    }
}
