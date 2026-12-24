import RicassoCore
import SwiftUI

/// The whole app at a glance: a row of keys, sound next to load, the last copies, and the slow facts at the bottom.
public struct PanelView: View {
    let model: AppModel
    let dropdown: Dropdown
    /// The panel grows by a line when there is a question or a warning, and its window has to follow.
    let onResize: () -> Void

    public static let width: CGFloat = 716

    public init(model: AppModel, dropdown: Dropdown = Dropdown(), onResize: @escaping () -> Void = {}) {
        self.model = model
        self.dropdown = dropdown
        self.onResize = onResize
    }

    public var body: some View {
        VStack(spacing: Theme.Space.gap) {
            Dashboard(model: model)
            StatusBar(gauges: model.gauges, actions: model.actions)
        }
        .padding(EdgeInsets(top: Theme.Space.edge, leading: Theme.Space.edge, bottom: 8, trailing: Theme.Space.edge))
        .frame(width: Self.width)
        // Its own height, whatever the window gives it at the moment.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in onResize() }
        .hostsDropdown(dropdown)
        .background(Glass())
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
        .id(model.preferences.values.language)
    }
}

/// The part that the panel and the first page of the window have in common.
struct Dashboard: View {
    let model: AppModel
    /// In the window the faders and the graphs take all the height that is left.
    var isSpacious = false

    var body: some View {
        VStack(spacing: Theme.Space.gap) {
            QuickKeys(model: model)
            // Under the keys and not above them: a question that comes up after a press must not push the key away from
            // under the pointer.
            notices
            HStack(spacing: Theme.Space.gap) {
                MixerTile(mixer: model.mixer, allowCapture: model.actions.allowCapture, openSettings: model.actions.openSoundAccess)
                VitalsTile(monitor: model.monitor).frame(width: 294)
            }
            .frame(minHeight: 204, maxHeight: isSpacious ? .infinity : 204)
            // The title sits on the upper edge of its tile and needs its share of the gap.
            .padding(.top, 5)
            if model.preferences.values.showsCopies {
                TapeTile(history: model.history, thumbnails: model.thumbnails, shortcuts: model.preferences.values.shortcuts, actions: model.actions, isInWindow: isSpacious)
                    .frame(height: 84)
                    .padding(.top, 5)
            }
        }
    }

    /// At most one at a time, the one that matters most first.
    @ViewBuilder private var notices: some View {
        if let problem = model.sleep.problem {
            if problem == .needsPermission {
                Strip(symbol: "lock", text: problem.words, action: L("Ввести пароль…", "Enter password…"), perform: model.actions.giveConsent, decline: model.sleep.dismissProblem)
            } else {
                Strip(symbol: "exclamationmark.triangle.fill", text: problem.words, action: L("Понятно", "Got it"), perform: model.sleep.dismissProblem)
            }
        } else if let updates = model.updates, let version = updates.question {
            Strip(
                symbol: "arrow.down.circle",
                text: model.sleep.isActive
                    ? L("Вышел Ricasso \(version). Перезапуск займёт секунду, Mac не уснёт.", "Ricasso \(version) is out. Restarting takes a second, the Mac stays awake.")
                    : L("Вышел Ricasso \(version). Перезапуск займёт секунду.", "Ricasso \(version) is out. Restarting takes a second."),
                action: L("Обновить", "Update"), perform: updates.install, decline: updates.putOff, declineTitle: L("Потом", "Later")
            )
        } else if model.invitation.isOpen {
            Strip(
                symbol: "power", text: L("Открывать Ricasso при входе? Сон и микрофон будут под присмотром.", "Open Ricasso at login? Sleep and the microphone will be looked after."),
                action: L("Открывать", "Open"), perform: model.invitation.accept, decline: model.invitation.decline
            )
        }
    }
}

/// One question or warning above everything else, with the button that settles it.
struct Strip: View {
    let symbol: String
    let text: String
    let action: String
    let perform: () -> Void
    var decline: (() -> Void)?
    var declineTitle = L("Не надо", "No, thanks")

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(Theme.amber).accessibilityHidden(true)
            Text(text).font(Theme.small).lineLimit(2).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            Spacer(minLength: 4)
            // The text gives way, the buttons never do.
            Group {
                if let decline { Button(declineTitle, action: decline).buttonStyle(QuietButtonStyle()) }
                Button(action: perform) { Text(action).font(Theme.bodyStrong).padding(.horizontal, 11).frame(height: 25) }.buttonStyle(KeyButtonStyle())
            }
            .fixedSize()
        }
        .foregroundStyle(Theme.ink)
        .padding(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 8))
        .background(Theme.amber.opacity(0.09), in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.amber.opacity(0.28), lineWidth: 1))
    }
}
