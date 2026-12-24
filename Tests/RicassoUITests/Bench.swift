import AppKit
@testable import RicassoUI
import SwiftUI
import Testing

/// A window outside of every screen with a real SwiftUI view in it. The tests press its buttons the way VoiceOver does,
/// by name, and move its faders the way a hand does, with mouse events.
final class Bench {
    let window: NSWindow
    private let hosting: NSHostingView<AnyView>

    init(_ view: some View) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        // SwiftUI names its elements only while somebody asks for them, and here nobody but us does.
        hosting = BenchView(rootView: AnyView(view.environment(\.accessibilityEnabled, true).environment(\.liesFlat, true)))
        window = BenchWindow(
            contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: hosting.fittingSize), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        draw()
    }

    isolated deinit { window.close() }

    /// The window never becomes key: that would take the keyboard away from whoever works at this Mac during the tests.
    /// So the view has to accept a click in a window that is not in front.
    private final class BenchView: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private final class BenchWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private func draw(_ seconds: TimeInterval = 0.03) {
        RunLoop.main.run(until: .now + seconds)
        hosting.layoutSubtreeIfNeeded()
    }

    /// Lets started tasks finish and SwiftUI redraw.
    func settle(_ seconds: TimeInterval = 0.05) async {
        draw()
        try? await Task.sleep(for: .seconds(seconds))
        draw()
    }

    /// The height the view would like to have, whatever its window gives it.
    var idealHeight: CGFloat { hosting.fittingSize.height }

    // MARK: By name

    /// The nodes of SwiftUI answer the accessibility calls without declaring the protocol, so they are asked by name. Those of
    /// an older macOS know fewer names, and a wrong one ends the process.
    private static func ask(_ node: NSObject, _ name: String) -> Any? {
        let question = "is" + name.prefix(1).uppercased() + name.dropFirst()
        return node.responds(to: Selector(name)) || node.responds(to: Selector(question)) ? node.value(forKey: name) : nil
    }

    struct Element {
        let node: NSObject
        /// In the coordinates of the view, from the upper left corner.
        let frame: CGRect

        private func text(_ key: String) -> String {
            switch Bench.ask(node, key) {
            case let text as String: text
            case let text as NSAttributedString: text.string
            case let number as NSNumber: number.stringValue
            default: ""
            }
        }

        var label: String { text("accessibilityLabel").isEmpty ? text("accessibilityTitle") : text("accessibilityLabel") }
        var value: String { text("accessibilityValue") }
        var role: String { text("accessibilityRole") }
        var isEnabled: Bool { Bench.ask(node, "accessibilityEnabled") as? Bool ?? true }
        var isSelected: Bool { Bench.ask(node, "accessibilitySelected") as? Bool ?? false }
        var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    }

    var elements: [Element] {
        var found: [Element] = []
        func visit(_ object: Any) {
            guard let node = object as? NSObject else { return }
            let screen = (Self.ask(node, "accessibilityFrame") as? NSValue)?.rectValue ?? .zero
            let local = window.convertFromScreen(screen)
            found.append(Element(node: node, frame: CGRect(x: local.minX, y: hosting.bounds.height - local.maxY, width: local.width, height: local.height)))
            let children = Self.ask(node, "accessibilityChildren") as? [Any] ?? []
            // A scroll area keeps what it shows under another name.
            (children.isEmpty && node is NSScrollView ? Self.ask(node, "accessibilityContents") as? [Any] ?? [] : children).forEach(visit)
        }
        (hosting.accessibilityChildren() ?? []).forEach(visit)
        return found
    }

    /// Everything that is read out, for "is it on the screen" questions.
    var words: [String] { elements.flatMap { [$0.label, $0.value] }.filter { !$0.isEmpty } }

    func element(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> Element {
        try #require(elements.first { $0.label == label }, "no element named «\(label)» among \(words)", sourceLocation: sourceLocation)
    }

    func press(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try element(label, sourceLocation: sourceLocation).node.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
        await settle()
    }

    func increment(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try element(label, sourceLocation: sourceLocation).node.perform(#selector(NSAccessibilityProtocol.accessibilityPerformIncrement))
        await settle()
    }

    // MARK: By hand

    private func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: NSPoint(x: point.x, y: hosting.bounds.height - point.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    func drag(from start: CGPoint, to end: CGPoint, steps: Int = 8) async {
        window.sendEvent(event(.leftMouseDown, start))
        draw()
        for step in 1...steps {
            let part = CGFloat(step) / CGFloat(steps)
            window.sendEvent(event(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part)))
            draw(0.01)
        }
        window.sendEvent(event(.leftMouseUp, end))
        await settle()
    }

    /// Only where nobody types, see `Keyboard.isFree`.
    func takeKeyboard() async {
        window.makeKeyAndOrderFront(nil)
        await settle(0.1)
    }

    func press(key code: UInt16, _ characters: String) async {
        window.sendEvent(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        )!)
        await settle(0.1)
    }

    func color(at point: CGPoint) -> NSColor? {
        guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return nil }
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / hosting.bounds.width
        return bitmap.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))
    }

    func click(_ point: CGPoint) async {
        window.sendEvent(event(.leftMouseDown, point))
        draw()
        window.sendEvent(event(.leftMouseUp, point))
        await settle()
    }
}
