import AppKit
import SwiftUI

/// A panel that takes the keyboard without taking the app in front out of focus. That is what lets the history paste
/// right where the cursor was.
final class FloatingPanel: NSPanel {
    /// Sees every key first. Returns `true` when the key is used up.
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onCancel: () -> Void = {}

    init(content: some View) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = [.intrinsicContentSize]
        contentView = hosting
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Letters being composed, as in Japanese, belong to the text field.
    private var isComposing: Bool { (firstResponder as? NSTextView)?.hasMarkedText() ?? false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !isComposing, onKey(event) { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !isComposing, onKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onCancel() }

    /// Without the keyboard the panel would hang above everything, deaf to Escape: after Command-Tab, Spotlight, a switch
    /// to another space, a click in our own settings.
    override func resignKey() {
        super.resignKey()
        guard isVisible else { return }
        // The next key window is not known yet at this moment.
        DispatchQueue.main.async { [weak self] in
            guard let self, isVisible, !isKeyWindow, !ownsKeyWindow else { return }
            onCancel()
        }
    }

    /// The keyboard went to a popover of this very panel.
    private var ownsKeyWindow: Bool {
        guard let key = NSApp.keyWindow else { return false }
        return key.parent === self || childWindows?.contains(key) == true
    }

    /// The size the content wants right now, with every change of the last moment in it.
    var fittingContentSize: NSSize {
        contentView?.layoutSubtreeIfNeeded()
        return contentView?.fittingSize ?? .zero
    }

    /// Through the animator, because a plain `setFrame` is undone by an opening that is still under way.
    func move(to frame: NSRect) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            animator().setFrame(frame, display: true)
        }
        invalidateShadow()
    }

    func appear() {
        let end = frame
        let isCalm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        alphaValue = 0
        if !isCalm { setFrameOrigin(NSPoint(x: end.minX, y: end.minY + 6)) }
        makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
            if !isCalm { animator().setFrame(end, display: true) }
        }
    }

    func disappear() {
        orderOut(nil)
    }
}

extension NSScreen {
    /// Where the user is looking: the screen with the pointer.
    static var current: NSScreen? {
        screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main
    }
}
