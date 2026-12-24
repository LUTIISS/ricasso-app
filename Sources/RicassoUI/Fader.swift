import SwiftUI

/// A vertical fader made of cells, like the meters of a mixing console. The whole column is the handle: drag it, scroll
/// over it, or use the arrows.
struct Fader: View {
    let name: String
    /// `nil` when there is nothing to turn, for example on a monitor with its own volume knob.
    let value: Double?
    var isMuted = false
    let set: (Double) -> Void

    @State private var isHeld = false
    @State private var isHovered = false
    @State private var height: CGFloat = 1
    @FocusState private var isFocused: Bool
    /// The frame is for the keyboard. Whoever takes a fader with the mouse sees where the hand is.
    @State private var isSteeredByKeys = false

    private static let cell = CGSize(width: 26, height: 4.5)
    private static let gap: CGFloat = 2.5
    private static let step = 0.05

    private var level: Double { value ?? 1 }

    var body: some View {
        Canvas { context, size in
            let cells = max(Int((size.height + Self.gap) / (Self.cell.height + Self.gap)), 2)
            // The cells share the height evenly, so that the ends of the column are the ends of the scale.
            let pitch = (size.height + Self.gap) / CGFloat(cells)
            let lit = level * Double(cells)
            for cell in 0..<cells {
                let rect = CGRect(
                    x: (size.width - Self.cell.width) / 2, y: size.height + Self.gap - CGFloat(cell + 1) * pitch,
                    width: Self.cell.width, height: pitch - Self.gap
                )
                // The upper cell fades in, so that a small movement is seen before it fills a whole one.
                let share = min(max(lit - Double(cell), 0), 1)
                let shape = Path(roundedRect: rect, cornerRadius: 1.2)
                context.fill(shape, with: .color(Theme.ink.opacity(0.075)))
                guard share > 0 else { continue }
                context.fill(shape, with: .color(color(at: Double(cell) / Double(cells - 1), isTop: Double(cell) + 1 >= lit).opacity(share)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        .contentShape(Rectangle())
        .focusRing(isFocused && isSteeredByKeys, radius: 3)
        .onHover { isHovered = $0 }
        .gesture(drag, isEnabled: value != nil)
        .background(ScrollCatcher { delta in
            guard let value else { return }
            set(min(max(value + delta / 220, 0), 1))
        })
        .focusable(value != nil)
        .focused($isFocused)
        .focusEffectDisabled()
        .onChange(of: isFocused) { isSteeredByKeys = isFocused && NSApp.currentEvent?.type == .keyDown }
        .onMoveCommand { direction in
            isSteeredByKeys = true
            switch direction {
            case .up: nudge(1)
            case .down: nudge(-1)
            default: break
            }
        }
        // To assistive technologies this is an ordinary slider, with everything they know how to do with one.
        .accessibilityRepresentation {
            Slider(value: Binding(get: { level }, set: { set($0) }), in: 0...1, step: Self.step) { Text(name) }
                .disabled(value == nil)
        }
    }

    /// Darker at the bottom, and the last lit cell is the one to take hold of.
    private func color(at place: Double, isTop: Bool) -> Color {
        if isMuted || value == nil { return Theme.inkFaint.opacity(0.7) }
        if isTop { return isHovered || isHeld ? .white : Theme.ink }
        return Theme.accentDeep.mix(with: Theme.accent, by: place)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                isHeld = true
                isSteeredByKeys = false
                set(min(max(1 - gesture.location.y / height, 0), 1))
            }
            .onEnded { _ in isHeld = false }
    }

    private func nudge(_ steps: Double) {
        guard let value else { return }
        set(min(max(((value / Self.step).rounded() + steps) * Self.step, 0), 1))
    }
}

/// SwiftUI has no scroll wheel events for a plain view. This one listens to the wheel and lets clicks through.
private struct ScrollCatcher: NSViewRepresentable {
    let onScroll: (Double) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onScroll = onScroll
    }

    final class CatcherView: NSView {
        var onScroll: (Double) -> Void = { _ in }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                // A swipe to the side moves along the row of faders and must not turn the one under the pointer.
                guard self.bounds.contains(point), abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return event }
                // Up is louder, whichever way the user scrolls documents.
                let direction: Double = event.isDirectionInvertedFromDevice ? -1 : 1
                self.onScroll(event.scrollingDeltaY * direction * (event.hasPreciseScrollingDeltas ? 1 : 11))
                return nil
            }
        }
    }
}
