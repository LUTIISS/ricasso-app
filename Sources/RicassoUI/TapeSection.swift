import RicassoCore
import SwiftUI

/// The last few copies side by side. A click puts one back on the pasteboard, a drag carries it into another app.
struct TapeTile: View {
    let history: ClipHistory
    let thumbnails: ClipThumbnails
    let shortcuts: [Command: Shortcut]
    let actions: AppActions
    /// In the window Ricasso itself is the app in front, and there is no selected text of somebody else's to correct.
    var isInWindow = false

    @State private var copiedID: Clip.ID?

    static let count = 5
    private static let cardHeight: CGFloat = 58

    var body: some View {
        Tile(title: L("буфер", "clipboard"), padding: EdgeInsets(top: 14, leading: 10, bottom: 10, trailing: 10), accessory: {
            HStack(spacing: 1) {
                tool(L("Текст с экрана", "Text from the screen"), "text.viewfinder", actions.copyScreenText)
                tool(L("Цвет с экрана", "Color from the screen"), "eyedropper", actions.pickColor)
                tool(L("Убрать оформление", "Remove formatting"), "textformat", actions.stripFormatting)
                if !isInWindow { tool(L("Исправить раскладку", "Fix the keyboard layout"), "character.cursor.ibeam", actions.fixLayout) }
                Button(action: actions.openHistory) {
                    HStack(spacing: 6) {
                        Text(L("вся история", "all history"))
                        if let shortcut = shortcuts[.history] { KeyCaps(keys: shortcut.keys) }
                    }
                }
                .buttonStyle(QuietButtonStyle(height: 20))
            }
        }) { cards }
    }

    @ViewBuilder private var cards: some View {
        let clips = Array(history.clips.prefix(Self.count))
        if history.intake == .blocked {
            message {
                Text(L("macOS не показывает Ricasso, что ты копируешь. Разреши ему вставку из других приложений.", "macOS does not let Ricasso see what you copy. Allow it to paste from other apps."))
                Button(L("Открыть Настройки", "Open Settings"), action: actions.openClipboardAccess).buttonStyle(QuietButtonStyle())
            }
        } else if clips.isEmpty {
            message { Text(history.intake == .paused ? L("Запоминание выключено в настройках.", "Remembering is off in the settings.") : L("Скопируй что-нибудь, и оно останется здесь.", "Copy something, and it will stay here.")) }
        } else {
            HStack(spacing: 8) {
                ForEach(clips) { clip in card(clip) }
                // Keeps the cards their size while there are only a few.
                ForEach(clips.count..<Self.count, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
            }
            .frame(height: Self.cardHeight)
        }
    }

    private func tool(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11, weight: .medium)) }
            .buttonStyle(QuietButtonStyle(height: 20))
            .help(title)
            .accessibilityLabel(title)
    }

    private func message(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8, content: content)
            .font(Theme.small)
            .foregroundStyle(Theme.inkMuted)
            .frame(maxWidth: .infinity, minHeight: Self.cardHeight)
    }

    private func card(_ clip: Clip) -> some View {
        Button {
            actions.copy(clip)
            copiedID = clip.id
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                if copiedID == clip.id { copiedID = nil }
            }
        } label: {
            ClipFace(clip: clip, thumbnails: thumbnails)
                .overlay { if copiedID == clip.id { CopiedMark() } }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous))
        }
        .buttonStyle(KeyButtonStyle())
        .modifier(Draggable(provider: clip.canBeDragged ? { actions.dragProvider(clip) } : nil))
        .help(clip.spoken)
        .accessibilityLabel(clip.spoken)
        .accessibilityValue(copiedID == clip.id ? L("В буфере", "On the clipboard") : "")
        .accessibilityHint(L("Кладёт обратно в буфер", "Puts it back on the clipboard"))
        .animation(Theme.hover, value: copiedID)
    }
}

private struct CopiedMark: View {
    var body: some View {
        ZStack {
            Theme.accent
            Label(L("в буфере", "copied"), systemImage: "checkmark").font(Theme.mono).foregroundStyle(Theme.onAccent)
        }
    }
}

private struct Draggable: ViewModifier {
    let provider: (() -> NSItemProvider)?

    func body(content: Content) -> some View {
        if let provider { content.onDrag(provider) } else { content }
    }
}

extension Clip {
    /// One drag carries one thing. Of several files only the first would arrive, and an object means nothing to a
    /// place it is dropped on: both are pasted instead.
    var canBeDragged: Bool {
        switch kind {
        case .object: false
        case .files: !text.contains("\n")
        default: true
        }
    }
}
