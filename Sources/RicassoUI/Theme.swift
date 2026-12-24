import AppKit
import SwiftUI

/// Colors, sizes and motion. A value used in more than one place belongs here.
///
/// Night blue behind tinted glass, and quiet steel on top of it. The looks come from the desktops people build on Linux:
/// tiles with a thin frame, a title set into the frame, a terminal typeface, graphs made of dots. Always dark, whatever
/// the system does: the tint is the point of it.
///
/// Three colors carry a meaning. Steel blue is "on". Coral is "you are muted" and "this cannot be undone lightly".
/// Amber is "have a look at this".
enum Theme {
    static let ink = Color(hex: 0xD3DCEC)
    static let inkMuted = Color(hex: 0x9BA8C3)
    /// Decoration only: too quiet for words that matter.
    static let inkFaint = Color(hex: 0x5D6A88)
    static let accent = Color(hex: 0x8BADE6)
    static let accentDeep = Color(hex: 0x4A6CA8)
    static let onAccent = Color(hex: 0x0C1424)
    /// The second and the third curve of a graph.
    static let teal = Color(hex: 0x7DB6C4)
    static let violet = Color(hex: 0xA49FDB)
    static let alert = Color(hex: 0xE58F8A)
    static let onAlert = Color(hex: 0x2A0F0E)
    static let amber = Color(hex: 0xDDB87C)

    /// The frame of a tile, and the same frame under the pointer.
    static let line = Color(hex: 0xA5BCE6).opacity(0.17)
    static let lineStrong = Color(hex: 0xA5BCE6).opacity(0.42)
    /// Surfaces on the glass: a tile, a key, a key under the pointer, something sunk in.
    static let tile = Color(hex: 0xA5BCE6).opacity(0.035)
    static let key = Color(hex: 0xA5BCE6).opacity(0.085)
    static let keyHover = Color(hex: 0xA5BCE6).opacity(0.15)
    static let well = Color(hex: 0x050912).opacity(0.42)
    /// A switch that is on, and one that silences. Lit from within and not filled: a bright block on dark glass tires the
    /// eyes, and these stay lit for hours.
    static let lit = accentDeep.opacity(0.3)
    static let silenced = alert.opacity(0.15)

    /// The tint of the glass, from the lit corner to the far one.
    static let glassTop = Color(hex: 0x18233B)
    static let glassBottom = Color(hex: 0x0D1424)
    /// The same color without anything behind it, for contrast checks and for people who switch transparency off.
    static let ground = Color(hex: 0x121B30)

    enum Radius {
        static let plate: CGFloat = 16
        static let tile: CGFloat = 10
        static let key: CGFloat = 8
        static let small: CGFloat = 5
    }

    enum Space {
        static let edge: CGFloat = 12
        static let gap: CGFloat = 10
    }

    /// Numbers, names and titles speak the terminal typeface, sentences the usual one: long lines read better in it.
    static let mono = Font.system(size: 11.5, design: .monospaced)
    static let monoSmall = Font.system(size: 10.5, design: .monospaced)
    static let title = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let number = Font.system(size: 26, weight: .medium, design: .monospaced)
    static let body = Font.system(size: 12.5)
    static let bodyStrong = Font.system(size: 12.5, weight: .medium)
    static let small = Font.system(size: 11.5)

    /// Things that answer the hand: quick, with a little weight.
    static let snap = Animation.spring(response: 0.28, dampingFraction: 0.82)
    static let hover = Animation.easeOut(duration: 0.12)
    /// A key that has changed its state. Without this it would jump from one look to the other.
    static let shift = Animation.easeOut(duration: 0.18)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: Glass

/// Tinted, polished glass: whatever is behind shines through a little, one corner catches the light, and a fine grain
/// keeps the gradient from showing steps. No glow and no refraction: it is looked at all day.
struct Glass: View {
    /// `nil` fills a window, which has corners and an edge of its own.
    var radius: CGFloat? = Theme.Radius.plate
    /// How much of the desktop is covered. Less than this, and small text stops being readable over a white page.
    static let tint = (top: 0.91, bottom: 0.95)
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if let radius { plate(RoundedRectangle(cornerRadius: radius, style: .continuous)) } else { layers }
    }

    private var layers: some View {
        ZStack {
            if reduceTransparency { Theme.ground } else { Backdrop() }
            LinearGradient(colors: [Theme.glassTop.opacity(Self.tint.top), Theme.glassBottom.opacity(Self.tint.bottom)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.055), .clear], center: .topLeading, startRadius: 0, endRadius: 420)
            Grain.image.resizable(resizingMode: .tile).opacity(0.5)
        }
        .accessibilityHidden(true)
    }

    private func plate(_ shape: RoundedRectangle) -> some View {
        layers.clipShape(shape)
        // The polished edge: bright where the light falls, almost gone on the other side.
        .overlay(shape.strokeBorder(
            LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.07), .white.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: 1
        ))
    }

    private struct Backdrop: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .hudWindow
            view.blendingMode = .behindWindow
            // Not dimmed when the window loses the keyboard: glass does not care who is typing.
            view.state = .active
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}

/// A tile of noise, made once. Every point is a little lighter or a little darker than nothing.
enum Grain {
    static let image: Image = {
        let side = 160
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        // The same grain at every launch: noise that changes would flicker between the panel and the window.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in 0..<side * side {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let value = Int((state >> 33) & 0xFF) - 128
            let alpha = UInt8(min(abs(value) / 14, 9))
            // Premultiplied: white points carry their alpha, black ones stay at zero.
            let level: UInt8 = value > 0 ? alpha : 0
            pixels[index * 4] = level
            pixels[index * 4 + 1] = level
            pixels[index * 4 + 2] = level
            pixels[index * 4 + 3] = alpha
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        return Image(decorative: image, scale: 2)
    }()
}

// MARK: Tiles

/// A tile with its title set into the frame, as in a terminal: `╭─ sound ──────── Studio Display ─╮`.
///
/// The frame lights up under the pointer. Tiling window managers call it "focus follows mouse".
struct Tile<Content: View, Accessory: View>: View {
    let title: String
    var padding = EdgeInsets(top: 14, leading: 12, bottom: 12, trailing: 12)
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    @State private var titleWidth: CGFloat = 0
    @State private var accessoryWidth: CGFloat = 0
    @State private var isHovered = false

    private static var inset: CGFloat { 14 }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .overlay {
                TileFrame(radius: Theme.Radius.tile, left: titleWidth, right: accessoryWidth, inset: Self.inset)
                    .stroke(isHovered ? Theme.lineStrong : Theme.line, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                Text(title)
                    .font(Theme.title)
                    .foregroundStyle(isHovered ? Theme.ink : Theme.inkMuted)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { titleWidth = $0 }
                    .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                    .offset(x: Self.inset)
                    .accessibilityAddTraits(.isHeader)
            }
            .overlay(alignment: .topTrailing) {
                accessory
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { accessoryWidth = $0 }
                    .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                    .offset(x: -Self.inset)
            }
            .onHover { isHovered = $0 }
            .animation(Theme.hover, value: isHovered)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
    }
}

extension Tile where Accessory == EmptyView {
    init(title: String, padding: EdgeInsets = EdgeInsets(top: 14, leading: 12, bottom: 12, trailing: 12), @ViewBuilder content: () -> Content) {
        self.init(title: title, padding: padding, accessory: { EmptyView() }, content: content)
    }
}

/// A rounded frame that leaves room for the words in its upper edge.
private nonisolated struct TileFrame: Shape {
    let radius: CGFloat
    let left: CGFloat
    let right: CGFloat
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        let gap: CGFloat = 6
        let rect = rect.insetBy(dx: 0.5, dy: 0.5)
        let leftStart = rect.minX + inset - gap
        let leftEnd = left > 0 ? rect.minX + inset + left + gap : leftStart
        let rightEnd = rect.maxX - inset + gap
        let rightStart = right > 0 ? rect.maxX - inset - right - gap : rightEnd
        return Path { path in
            path.move(to: CGPoint(x: leftEnd, y: rect.minY))
            path.addLine(to: CGPoint(x: max(rightStart, leftEnd), y: rect.minY))
            path.move(to: CGPoint(x: rightEnd, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
            path.addLine(to: CGPoint(x: leftStart, y: rect.minY))
        }
    }
}

// MARK: Buttons and menus

/// A key: a surface of its own, reacts to the pointer and gives in when pressed.
struct KeyButtonStyle: ButtonStyle {
    enum Tone {
        case plain
        /// The one button that moves things on.
        case accent
        /// Moves something to the Trash.
        case alert
        /// A switch that is on, and one that silences.
        case on, off
        /// A switch that did not do what it was told.
        case warning
    }

    var radius = Theme.Radius.key
    var tone = Tone.plain

    func makeBody(configuration: Configuration) -> some View {
        KeyBody(configuration: configuration, radius: radius, tone: tone)
    }

    private struct KeyBody: View {
        let configuration: Configuration
        let radius: CGFloat
        let tone: Tone
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            configuration.label
                .foregroundStyle(ink)
                .background(surface, in: shape)
                .overlay(shape.strokeBorder(frame, lineWidth: 1))
                .contentShape(shape)
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .onHover { isHovered = $0 }
                .animation(Theme.hover, value: isHovered)
                .animation(Theme.hover, value: configuration.isPressed)
                .animation(Theme.shift, value: tone)
        }

        private var ink: Color {
            switch tone {
            case .plain, .on, .off, .warning: Theme.ink
            case .accent: Theme.onAccent
            case .alert: Theme.onAlert
            }
        }

        private var frame: Color {
            switch tone {
            case .plain: isHovered ? Theme.lineStrong : Theme.line
            case .accent, .alert: .clear
            case .on: Theme.accent.opacity(isHovered ? 0.95 : 0.65)
            case .off: Theme.alert.opacity(isHovered ? 0.95 : 0.7)
            case .warning: Theme.amber.opacity(isHovered ? 0.95 : 0.7)
            }
        }

        private var surface: Color {
            switch tone {
            case .plain: isHovered ? Theme.keyHover : Theme.key
            case .accent: Theme.accent
            case .alert: Theme.alert
            case .on: Theme.lit
            case .off: Theme.silenced
            case .warning: Theme.amber.opacity(0.12)
            }
        }
    }
}

/// Text that can be clicked: no frame until the pointer comes.
struct QuietButtonStyle: ButtonStyle {
    var height: CGFloat = 24
    /// Its list is open.
    var isHeld = false

    func makeBody(configuration: Configuration) -> some View {
        QuietBody(configuration: configuration, height: height, isHeld: isHeld)
    }

    private struct QuietBody: View {
        let configuration: Configuration
        let height: CGFloat
        let isHeld: Bool
        @State private var isHovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let isLit = (isHovered || isHeld) && isEnabled
            configuration.label
                .font(Theme.mono)
                .foregroundStyle(isLit ? Theme.ink : Theme.inkMuted)
                .padding(.horizontal, 7)
                .frame(height: height)
                .background(Theme.key.opacity(isLit ? 1 : 0), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                .contentShape(Rectangle())
                .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
                .onHover { isHovered = $0 }
                .animation(Theme.hover, value: isHovered)
                .animation(Theme.hover, value: configuration.isPressed)
        }
    }
}

/// The keyboard focus, the same everywhere.
struct FocusRing: ViewModifier {
    let isFocused: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: radius + 2, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2).padding(-3)
            }
        }
    }
}

extension View {
    func focusRing(_ isFocused: Bool, radius: CGFloat = Theme.Radius.key) -> some View {
        modifier(FocusRing(isFocused: isFocused, radius: radius))
    }
}

/// Shows a shortcut the way it is printed on the keys.
struct KeyCaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key).font(.system(size: 10.5, weight: .medium)).frame(minWidth: 11)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(keys.joined(separator: " "))
    }
}

/// A warning sign with the whole story behind it.
struct TroubleMark: View {
    let text: String
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10.5)).foregroundStyle(Theme.amber)
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            Text(text).font(Theme.body).fixedSize(horizontal: false, vertical: true).frame(width: 240, alignment: .leading).padding(14)
        }
        .help(text)
        .accessibilityLabel(text)
    }
}

// MARK: Lists

extension EnvironmentValues {
    /// On the test bench lists lie flat: SwiftUI does not tell the tests what is inside of a scroll view.
    @Entry var liesFlat = false
}

/// A list of rows that scrolls when there are more of them than fit.
struct ScrollList<Rows: View>: View {
    @ViewBuilder let rows: Rows
    @Environment(\.liesFlat) private var liesFlat

    var body: some View {
        if liesFlat {
            VStack(spacing: 0) { rows }.frame(maxHeight: .infinity, alignment: .top)
        } else {
            ScrollView { LazyVStack(spacing: 0) { rows } }.scrollIndicators(.never)
        }
    }
}
