import AppKit
import RicassoCore
import SwiftUI

/// One line of a list behind an arrow. Described and not drawn, so that all lists look alike and the tests can read them.
struct Choice {
    var title: String
    var symbol: String?
    /// An app is shown with its own icon.
    var appID: String?
    /// `nil` for a line that does something, otherwise whether it is ticked.
    var isOn: Bool?
    var isEnabled = true
    /// A tick that is only set or taken away leaves the list open: one wants to see it change.
    var staysOpen = false
    /// Further lines behind this one. They take the place of the list.
    var more: [ChoiceGroup]?
    var perform: () -> Void = {}
}

struct ChoiceGroup {
    var title: String?
    var choices: [Choice]
}

/// The one list that is open in a window, if any.
///
/// These are not the menus of macOS. Those open next to the arrow and not under the key it belongs to, indent every line
/// differently depending on what else is in the list, and look like a visitor on the dark glass.
@Observable
@MainActor public final class Dropdown {
    struct Opened {
        let name: String
        /// Of the key the list belongs to, in the coordinates of the window.
        let anchor: CGRect
        /// Asked for again whenever something changes, so that ticks are always true.
        let groups: () -> [ChoiceGroup]
    }

    private(set) var opened: Opened?
    /// The title of the line whose further lines are shown.
    private(set) var inside: String?
    fileprivate(set) var highlighted: Int?
    @ObservationIgnored private var keys: Any?

    nonisolated static let space = "dropdown"

    public init() {}

    isolated deinit { stopListening() }

    public var isOpen: Bool { opened != nil }

    func toggle(_ name: String, under anchor: CGRect, _ groups: @escaping () -> [ChoiceGroup]) {
        if opened?.name == name { return close() }
        opened = Opened(name: name, anchor: anchor, groups: groups)
        inside = nil
        highlighted = nil
        listen()
    }

    public func close() {
        guard opened != nil else { return }
        opened = nil
        inside = nil
        highlighted = nil
        stopListening()
    }

    var groups: [ChoiceGroup] {
        let all = opened?.groups() ?? []
        guard let inside else { return all }
        return all.lazy.flatMap(\.choices).first { $0.title == inside }?.more ?? all
    }

    private var choices: [Choice] { groups.flatMap(\.choices) }

    func choose(_ choice: Choice) {
        guard choice.isEnabled else { return }
        if choice.more != nil {
            inside = choice.title
            highlighted = nil
            return
        }
        // Closed first: what the choice does may open something of its own.
        if !choice.staysOpen { close() }
        choice.perform()
    }

    func goBack() {
        inside = nil
        highlighted = nil
    }

    // MARK: Keyboard

    enum Key {
        case up, down, enter, forward, back, cancel

        init?(code: UInt16) {
            switch code {
            case 126: self = .up
            case 125: self = .down
            case 36, 76, 49: self = .enter
            case 124: self = .forward
            case 123: self = .back
            case 53: self = .cancel
            default: return nil
            }
        }
    }

    func handle(_ key: Key) {
        let choices = choices
        switch key {
        case .up, .down:
            let places = choices.indices.filter { choices[$0].isEnabled }
            guard !places.isEmpty else { return }
            let here = highlighted.flatMap(places.firstIndex)
            let next = key == .down ? (here ?? -1) + 1 : (here ?? places.count) - 1
            highlighted = places[(next + places.count) % places.count]
        case .enter: if let highlighted, choices.indices.contains(highlighted) { choose(choices[highlighted]) }
        case .forward: if let highlighted, choices.indices.contains(highlighted), choices[highlighted].more != nil { choose(choices[highlighted]) }
        case .back: goBack()
        case .cancel: if inside == nil { close() } else { goBack() }
        }
    }

    /// While a list is open, the arrows and Escape belong to it. Everything else closes it and goes where it was going.
    private func listen() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            guard let key = Key(code: event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
                close()
                return event
            }
            handle(key)
            return nil
        }
    }

    private func stopListening() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
    }
}

extension View {
    /// Gives the lists of everything inside a place to open in.
    func hostsDropdown(_ dropdown: Dropdown) -> some View {
        overlay { DropdownLayer(dropdown: dropdown) }
            .coordinateSpace(.named(Dropdown.space))
            .environment(dropdown)
    }
}

/// Lies over the whole window while a list is open: a click anywhere else closes it.
private struct DropdownLayer: View {
    let dropdown: Dropdown
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { area in
            if let opened = dropdown.opened {
                let place = DropdownPlace(anchor: opened.anchor, groups: dropdown.groups, isInside: dropdown.inside != nil, area: area.size)
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001).onTapGesture(perform: dropdown.close).accessibilityHidden(true)
                    DropdownList(dropdown: dropdown, name: opened.name)
                        .frame(width: place.frame.width, height: place.frame.height)
                        .offset(x: place.frame.minX, y: place.frame.minY)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: place.isAbove ? 4 : -4)))
            }
        }
        .animation(.easeOut(duration: 0.12), value: dropdown.isOpen)
        .onDisappear(perform: dropdown.close)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in dropdown.close() }
    }
}

/// Under the key and as wide as it, or wider. Above it when there is no room below.
struct DropdownPlace {
    let frame: CGRect
    let isAbove: Bool

    static let row: CGFloat = 28
    static let heading: CGFloat = 24
    static let divider: CGFloat = 9
    static let padding: CGFloat = 6
    static let narrowest: CGFloat = 212
    static let widest: CGFloat = 340
    private static let gap: CGFloat = 6
    private static let margin: CGFloat = 12

    init(anchor: CGRect, groups: [ChoiceGroup], isInside: Bool, area: CGSize) {
        let wanted = Self.height(of: groups, isInside: isInside)
        let below = area.height - anchor.maxY - Self.gap - Self.margin
        let above = anchor.minY - Self.gap - Self.margin
        isAbove = wanted > below && above > below
        let size = CGSize(width: max(anchor.width, Self.width(of: groups)), height: min(wanted, max(isAbove ? above : below, Self.row * 3)))
        let x = max(min(anchor.minX, area.width - Self.margin - size.width), Self.margin)
        frame = CGRect(origin: CGPoint(x: x, y: isAbove ? anchor.minY - Self.gap - size.height : anchor.maxY + Self.gap), size: size)
    }

    /// Wide enough for the longest line and the longest title.
    static func width(of groups: [ChoiceGroup]) -> CGFloat {
        func width(_ words: String, _ font: NSFont) -> CGFloat { (words as NSString).size(withAttributes: [.font: font]).width }
        let look = DropdownRow.Look(groups.flatMap(\.choices))
        let front: CGFloat = (look.hasTicks ? 20 : 0) + (look.hasIcons ? 26 : 0)
        var longest: CGFloat = 0
        for group in groups {
            if let title = group.title { longest = max(longest, width(title, .monospacedSystemFont(ofSize: 11, weight: .medium))) }
            for choice in group.choices {
                longest = max(longest, front + width(choice.title, .systemFont(ofSize: 12.5)) + (choice.more == nil ? 0 : 18))
            }
        }
        let whole = longest.rounded(.up) + (DropdownRow.inset + padding) * 2 + 6
        return min(max(whole, narrowest), widest)
    }

    static func height(of groups: [ChoiceGroup], isInside: Bool) -> CGFloat {
        let rows = groups.reduce(0) { $0 + CGFloat($1.choices.count) * row + ($1.title == nil ? 0 : heading) }
        return rows + CGFloat(max(groups.count - 1, 0)) * divider + (isInside ? row + divider : 0) + padding * 2
    }
}

private struct DropdownList: View {
    let dropdown: Dropdown
    let name: String
    @Environment(\.liesFlat) private var liesFlat

    var body: some View {
        let groups = dropdown.groups
        let all = groups.flatMap(\.choices)
        // Every line of a list starts at the same place, whatever stands in front of the others.
        let look = DropdownRow.Look(all)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile + 1, style: .continuous)
        Group {
            if liesFlat { rows(groups, look) } else {
                ScrollView { rows(groups, look) }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            }
        }
        .background(Theme.ground.opacity(0.985), in: shape)
        .overlay(shape.strokeBorder(Theme.lineStrong.opacity(0.8), lineWidth: 1))
        .clipShape(shape)
        .shadow(color: .black.opacity(0.42), radius: 16, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, dropdown.close)
    }

    private func rows(_ groups: [ChoiceGroup], _ look: DropdownRow.Look) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let inside = dropdown.inside {
                BackRow(title: inside, goBack: dropdown.goBack)
                line
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { number, group in
                if number > 0 { line }
                if let title = group.title {
                    Text(title).font(Theme.title).foregroundStyle(Theme.inkMuted).lineLimit(1)
                        .padding(.horizontal, DropdownRow.inset)
                        .frame(height: DropdownPlace.heading)
                        .accessibilityAddTraits(.isHeader)
                }
                let first = groups[..<number].reduce(0) { $0 + $1.choices.count }
                ForEach(Array(group.choices.enumerated()), id: \.offset) { index, choice in
                    DropdownRow(choice: choice, look: look, isHighlighted: dropdown.highlighted == first + index) { dropdown.choose(choice) }
                        .onHover { isInside in
                            if isInside { dropdown.highlighted = first + index } else if dropdown.highlighted == first + index { dropdown.highlighted = nil }
                        }
                }
            }
        }
        .padding(DropdownPlace.padding)
    }

    private var line: some View {
        Rectangle().fill(Theme.line).frame(height: 1).padding(.horizontal, DropdownRow.inset).frame(height: DropdownPlace.divider)
    }
}

private struct DropdownRow: View {
    struct Look {
        let hasTicks: Bool
        let hasIcons: Bool

        init(_ choices: [Choice]) {
            hasTicks = choices.contains { $0.isOn != nil }
            hasIcons = choices.contains { $0.symbol != nil || $0.appID != nil }
        }
    }

    let choice: Choice
    let look: Look
    let isHighlighted: Bool
    let perform: () -> Void

    static let inset: CGFloat = 9

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 8) {
                if look.hasTicks {
                    Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.accent)
                        .opacity(choice.isOn == true ? 1 : 0).frame(width: 12)
                }
                if look.hasIcons { icon.frame(width: 18, height: 18) }
                Text(choice.title).font(Theme.body).foregroundStyle(choice.isEnabled ? Theme.ink : Theme.inkMuted).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if choice.more != nil { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.inkMuted) }
            }
            .padding(.horizontal, Self.inset)
            .frame(height: DropdownPlace.row)
            .background(isHighlighted && choice.isEnabled ? Theme.keyHover : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small + 1, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle())
        .focusable(false)
        .disabled(!choice.isEnabled)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(choice.isOn == true ? .isSelected : [])
    }

    @ViewBuilder private var icon: some View {
        if let id = choice.appID { AppIcon(id: id, size: 18) } else if let symbol = choice.symbol {
            Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(Theme.inkMuted)
        }
    }
}

/// The plain style of SwiftUI dims what is switched off until it cannot be read.
private struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
}

private struct BackRow: View {
    let title: String
    let goBack: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: goBack) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold)).frame(width: 12)
                Text(title).font(Theme.title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isHovered ? Theme.ink : Theme.inkMuted)
            .padding(.horizontal, DropdownRow.inset)
            .frame(height: DropdownPlace.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { isHovered = $0 }
        .accessibilityLabel(L("Назад", "Back"))
        .accessibilityValue(title)
    }
}

// MARK: What opens a list

extension View {
    /// Tells where this view is, for a list that has to open right under it.
    func reportsPlace(_ report: @escaping (CGRect) -> Void) -> some View {
        onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Dropdown.space)) }, action: report)
    }
}

/// Quiet text with a list behind it.
struct QuietMenu<Face: View>: View {
    let name: String
    var value = ""
    var height: CGFloat = 24
    let groups: () -> [ChoiceGroup]
    @ViewBuilder let face: Face

    @Environment(Dropdown.self) private var dropdown
    @State private var place = CGRect.zero

    var body: some View {
        Button { dropdown.toggle(name, under: place, groups) } label: { face }
            .buttonStyle(QuietButtonStyle(height: height, isHeld: dropdown.opened?.name == name))
            .fixedSize()
            .reportsPlace { place = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(value)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { dropdown.toggle(name, under: place, groups) }
    }
}

/// The small arrow that says "there is more behind this".
struct MenuArrow: View {
    var body: some View {
        Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
    }
}
