import AppKit
import RicassoCore
import SwiftUI

/// The clipboard history: a list on the left, the whole clip on the right. Lives by the keyboard, works with the mouse.
public struct HistoryView: View {
    @Bindable var browser: HistoryBrowser
    let intake: ClipHistory.Intake
    let thumbnails: ClipThumbnails
    let contents: (Clip) -> ClipContents?
    let perform: (HistoryBrowser.Action) -> Void

    @State private var shownClip: ShownClip?
    @FocusState private var isSearching: Bool

    public static let size = CGSize(width: 716, height: 448)

    public init(
        browser: HistoryBrowser, intake: ClipHistory.Intake = .open, thumbnails: ClipThumbnails, contents: @escaping (Clip) -> ClipContents?,
        perform: @escaping (HistoryBrowser.Action) -> Void
    ) {
        self.browser = browser
        self.intake = intake
        self.thumbnails = thumbnails
        self.contents = contents
        self.perform = perform
    }

    public var body: some View {
        let results = browser.results
        let selected = browser.selected(in: results)
        VStack(spacing: 0) {
            search
            line
            HStack(spacing: 0) {
                if results.isEmpty {
                    empty
                } else {
                    list(results, selected: selected).frame(width: 306)
                    Rectangle().fill(Theme.line).frame(width: 1)
                    if let selected {
                        ClipDetail(clip: selected, thumbnails: thumbnails, contents: shownClip?.id == selected.id ? shownClip?.contents : nil).id(selected.id)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            line
            footer(selected)
        }
        // The window lives on when the language changes, and every opening looks here anew.
        .id(Language.current)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Glass())
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
        .onAppear { isSearching = true }
        // The view outlives the window: `onAppear` comes once, an opening comes every time.
        .onChange(of: browser.openings) { isSearching = true }
        .onChange(of: selected?.id, initial: true) {
            // Read once per selection, not on every keystroke in the search. A picture comes on its own way.
            shownClip = selected.flatMap { $0.kind == .image ? nil : ShownClip(id: $0.id, contents: contents($0)) }
        }
        .onChange(of: selected?.id) {
            // The focus stays in the search field, so VoiceOver would not notice the arrows.
            if let selected { AccessibilityNotification.Announcement(selected.spoken).post() }
        }
    }

    private struct ShownClip {
        let id: Clip.ID
        let contents: ClipContents?
    }

    private var line: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    // MARK: Search

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.inkMuted)
            TextField(L("Найти в буфере", "Search the clipboard"), text: $browser.query)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(Theme.ink)
                .focused($isSearching)
            KindFilter(selection: browser.kind, choose: browser.show)
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .frame(height: 52)
    }

    // MARK: List

    private func list(_ results: [Clip], selected: Clip?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { index, clip in
                        Button {
                            // The first click shows, the second one pastes.
                            if clip.id == selected?.id { perform(.paste(clip, plain: false)) } else { browser.select(clip.id) }
                        } label: {
                            ClipRow(clip: clip, digit: index < 9 ? index + 1 : nil, isSelected: clip.id == selected?.id, thumbnails: thumbnails)
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .id(clip.id)
                        .accessibilityAddTraits(clip.id == selected?.id ? .isSelected : [])
                    }
                }
                .padding(8)
            }
            .onChange(of: selected?.id) { _, id in
                if let id { proxy.scrollTo(id) }
            }
            .onChange(of: browser.openings) {
                if let first = results.first { proxy.scrollTo(first.id, anchor: .top) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Text(emptyWords.title).font(Theme.bodyStrong).foregroundStyle(Theme.ink)
            Text(emptyWords.detail).font(Theme.small).foregroundStyle(Theme.inkMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyWords: (title: String, detail: String) {
        guard browser.query.isEmpty, browser.kind == nil else { return (L("Ничего не нашлось", "Nothing found"), L("Поиск понимает и текст в неверной раскладке.", "Text typed in the wrong keyboard layout is understood too.")) }
        return switch intake {
        case .open: (L("Здесь появится всё, что ты скопируешь", "Everything you copy will show up here"), L("Пароли из Safari, «Паролей» и менеджеров паролей не запоминаются.", "Passwords from Safari, Passwords and password managers are never remembered."))
        case .blocked: (L("macOS не показывает Ricasso, что ты копируешь", "macOS does not let Ricasso see what you copy"), L("Разреши ему вставку из других приложений: Настройки, Конфиденциальность.", "Allow it to paste from other apps: System Settings, Privacy & Security."))
        case .paused: (L("Запоминание выключено", "Remembering is off"), L("Включается в настройках Ricasso, на вкладке «Буфер».", "Turn it on in the settings of Ricasso, under Clipboard."))
        }
    }

    // MARK: Footer

    private func footer(_ selected: Clip?) -> some View {
        HStack(spacing: 2) {
            action(L("Вставить", "Paste"), ["↩"], .enter)
            action(L("Без оформления", "Plain text"), ["⇧", "↩"], .plainEnter)
            Spacer()
            action(selected?.isPinned == true ? L("Открепить", "Unpin") : L("Закрепить", "Pin"), ["⌘", "P"], .pin)
            action(L("Удалить", "Delete"), ["⌘", "⌫"], .remove)
        }
        .disabled(selected == nil)
        .padding(.horizontal, 10)
        .frame(height: 42)
    }

    private func action(_ title: String, _ keys: [String], _ key: HistoryBrowser.Key) -> some View {
        Button {
            if let result = browser.handle(key) { perform(result) }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                KeyCaps(keys: keys).opacity(0.75)
            }
        }
        .buttonStyle(QuietButtonStyle())
        .focusable(false)
    }
}

private struct KindFilter: View {
    let selection: Clip.Kind?
    let choose: (Clip.Kind?) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach([nil] + Clip.Kind.filters, id: \.self) { kind in
                Button { choose(kind) } label: {
                    Text(kind?.title ?? L("Всё", "All"))
                        .font(Theme.mono)
                        .foregroundStyle(kind == selection ? Theme.ink : Theme.inkMuted)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(kind == selection ? Theme.keyHover : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityAddTraits(kind == selection ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.small + 2, style: .continuous))
        .help(L("Tab переключает", "Tab switches"))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Что показывать", "What to show"))
    }
}

private struct ClipRow: View {
    let clip: Clip
    let digit: Int?
    let isSelected: Bool
    let thumbnails: ClipThumbnails
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            badge.frame(width: 26, height: 26)
            Text(title).font(Theme.body).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(clip.kind == .files ? .middle : .tail)
            Spacer(minLength: 0)
            if clip.isPinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.inkMuted) }
            if let digit { KeyCaps(keys: ["⌘", "\(digit)"]).foregroundStyle(Theme.inkMuted).opacity(isSelected ? 1 : 0.7) }
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
        .background(isSelected ? Theme.keyHover : isHovered ? Theme.key.opacity(0.7) : .clear, in: shape)
        .overlay(shape.strokeBorder(Theme.line, lineWidth: isSelected ? 1 : 0))
        .contentShape(shape)
        .onHover { isHovered = $0 }
        .accessibilityElement()
        .accessibilityLabel(clip.spoken + (clip.isPinned ? L(", закреплено", ", pinned") : ""))
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous) }

    private var title: String {
        switch clip.kind {
        case .files: clip.text.replacingOccurrences(of: "\n", with: ", ")
        case .link: LinkParts(clip.text).host + LinkParts(clip.text).path
        case .image, .object: clip.name
        default: clip.text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? clip.text
        }
    }

    @ViewBuilder private var badge: some View {
        let small = RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
        switch clip.kind {
        case .color:
            small.fill(ColorCode(clip.text)?.color ?? Theme.well).overlay(small.strokeBorder(Theme.line, lineWidth: 1))
        case .image, .files, .object:
            ClipFace(clip: clip, thumbnails: thumbnails, isBadge: true).clipShape(small)
        case .text, .link:
            if let source = clip.source { AppIcon(id: source.bundleID, size: 24) } else {
                Image(systemName: clip.kind == .link ? "link" : "text.alignleft").foregroundStyle(Theme.inkMuted)
            }
        }
    }
}

/// The clip as it is, with where and when it came from.
private struct ClipDetail: View {
    let clip: Clip
    let thumbnails: ClipThumbnails
    let contents: ClipContents?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            face.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text(origin)
                .font(Theme.small)
                .foregroundStyle(Theme.inkMuted)
                .lineLimit(1)
                .padding(.horizontal, 18)
                .padding(.bottom, 14)
        }
    }

    @ViewBuilder private var face: some View {
        switch clip.kind {
        case .text, .link:
            ScrollView {
                Text(contents?.plainText.map { String($0.prefix(20_000)) } ?? clip.text)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(18)
            }
        case .color:
            if let code = ColorCode(clip.text) {
                VStack(alignment: .leading, spacing: 12) {
                    RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).fill(code.color)
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                    Text(code.hex).font(Theme.number).foregroundStyle(Theme.ink)
                    Text(code.function).font(Theme.small).foregroundStyle(Theme.inkMuted).textSelection(.enabled)
                }
                .padding(18)
            }
        case .image:
            let picture = thumbnails.picture(of: clip, .large)
            Group {
                // The small one is there already, or almost. It holds the place until the sharp one comes.
                if let image = picture.image ?? thumbnails.picture(of: clip, .small).image {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                } else if picture.isUnreadable {
                    VStack(spacing: 10) {
                        Image(systemName: "photo").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.inkMuted)
                        Text(L("Показать не получилось, но вставится она как есть.", "It cannot be shown, but it will be pasted as it is.")).font(Theme.small).foregroundStyle(Theme.inkMuted)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(18)
        case .files:
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(contents?.fileURLs ?? [], id: \.self) { url in
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(url.lastPathComponent).font(Theme.body).foregroundStyle(Theme.ink)
                                Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                    .font(Theme.small).foregroundStyle(Theme.inkMuted)
                            }
                            .lineLimit(1)
                            .truncationMode(.middle)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(18)
            }
        case .object:
            VStack(spacing: 10) {
                Image(systemName: "square.on.square.dashed").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.inkMuted)
                Text(clip.name).font(Theme.bodyStrong).foregroundStyle(Theme.ink)
                Text(L("Вставится как есть, туда, где его понимают.", "It will be pasted as it is, wherever it is understood.")).font(Theme.small).foregroundStyle(Theme.inkMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var origin: String {
        var parts: [String] = []
        if let source = clip.source { parts.append(source.name) }
        parts.append(clip.copiedAt.formatted(.relative(presentation: .named).locale(Language.current.locale)))
        switch clip.kind {
        case .image: parts.append(Int64(clip.byteCount).fileWords)
        case .text: parts.append(letters(contents?.plainText?.count ?? clip.text.count))
        default: break
        }
        return parts.joined(separator: ", ")
    }

    private func letters(_ count: Int) -> String { L(plural(count, "знак", "знака", "знаков"), counted(count, "character", "characters")) }
}

extension HistoryBrowser.Key {
    private static let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// `nil` for keys that belong to the search field.
    public init?(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        let modifiers = flags.intersection([.command, .shift, .option, .control])
        switch (keyCode, modifiers) {
        case (126, []): self = .up
        case (125, []): self = .down
        case (126, .command): self = .first
        case (125, .command): self = .last
        case (36, []), (76, []): self = .enter
        case (36, .shift), (76, .shift): self = .plainEnter
        case (48, []): self = .nextKind
        case (48, .shift): self = .previousKind
        case (53, []): self = .escape
        case (51, .command): self = .remove
        case (35, .command): self = .pin
        case (_, .command):
            guard let index = Self.digits.firstIndex(of: keyCode) else { return nil }
            self = .digit(index + 1)
        default: return nil
        }
    }
}
