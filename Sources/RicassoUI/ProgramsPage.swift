import RicassoCore
import SwiftUI

/// Removing apps with everything they have left. A list on the left, what will go on the right, and one button.
struct ProgramsPage: View {
    @Bindable var programs: Programs
    let monitor: Monitor
    let actions: AppActions

    var body: some View {
        VStack(spacing: Theme.Space.gap) {
            HStack(spacing: Theme.Space.gap) {
                SectionSwitch(programs: programs).disabled(programs.isWorking)
                Spacer()
                if programs.section == .apps { SearchField(text: $programs.query, prompt: L("Найти программу", "Search apps")).frame(width: 250) }
            }
            .frame(height: 30)
            if !programs.seesEverything {
                Strip(
                    symbol: "lock", text: L("Без полного доступа к диску macOS прячет папки программ и спрашивает про каждую.", "Without full disk access macOS hides the folders of apps and asks about every one of them."), action: L("Открыть Настройки", "Open Settings"),
                    perform: actions.openDiskAccess
                )
            }
            ResultStrip(programs: programs, openTrash: actions.openTrash)
            HStack(spacing: Theme.Space.gap) {
                switch programs.section {
                case .apps:
                    AppsTile(programs: programs).frame(width: 316)
                    TracesTile(programs: programs, showInFinder: actions.showInFinder)
                case .leftovers: LeftoversTile(programs: programs, showInFinder: actions.showInFinder)
                case .caches: CachesTile(programs: programs, showInFinder: actions.showInFinder)
                }
            }
            // What goes was decided with the press. Until it has gone, nothing here can be changed.
            .disabled(programs.isWorking)
            .padding(.top, 5)
            Footer(programs: programs)
        }
        .task {
            await programs.load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if monitor.isWatched { programs.lookWhetherOpen() }
            }
        }
    }
}

private struct SectionSwitch: View {
    let programs: Programs

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Programs.Section.allCases, id: \.self) { section in
                let isOpen = programs.section == section
                Button { Task { await programs.open(section) } } label: {
                    Text(section.title).font(Theme.mono).foregroundStyle(isOpen ? Theme.ink : Theme.inkMuted)
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(isOpen ? Theme.keyHover : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.small + 1, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOpen ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous))
    }
}

extension Programs.Section {
    var title: String {
        switch self {
        case .apps: L("Программы", "Apps")
        case .leftovers: L("Хвосты", "Leftovers")
        case .caches: L("Кэш", "Caches")
        }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.inkMuted).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(Theme.body).foregroundStyle(Theme.ink).focused($isFocused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.inkMuted) }
                    .buttonStyle(.plain).accessibilityLabel(L("Очистить поиск", "Clear the search"))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Theme.well, in: RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous))
        .focusRing(isFocused)
    }
}

/// What has just happened, and the way back.
private struct ResultStrip: View {
    let programs: Programs
    let openTrash: () -> Void

    var body: some View {
        if let refusal = programs.refusal {
            Strip(symbol: "exclamationmark.triangle.fill", text: refusal, action: L("Понятно", "Got it"), perform: programs.dismissResult)
        }
        if let removal = programs.lastRemoval {
            HStack(spacing: 10) {
                Image(systemName: removal.needsPassword ? "lock" : "checkmark").font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(removal.stayed.isEmpty && !removal.needsPassword ? Theme.accent : Theme.amber).accessibilityHidden(true)
                Text(words(removal)).font(Theme.small).foregroundStyle(Theme.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Group {
                    Button(removal.needsPassword ? L("Вернуть с паролем…", "Put back with a password…") : L("Вернуть", "Put back")) { Task { await programs.undo() } }.buttonStyle(QuietButtonStyle())
                    Button(L("Открыть Корзину", "Open the Trash"), action: openTrash).buttonStyle(QuietButtonStyle())
                    Button(L("Понятно", "Got it"), action: programs.dismissResult).buttonStyle(QuietButtonStyle())
                }
                .fixedSize()
                .disabled(programs.isWorking)
            }
            .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 8))
            .background(Theme.tile, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        }
    }

    private func words(_ removal: Programs.Removal) -> String {
        if removal.needsPassword {
            return L("Осталось в Корзине: \(removal.moves.map { Programs.name(of: $0.from) }.joined(separator: ", ")). Это файлы другого владельца, их возвращает администратор.", "Still in the Trash: \(removal.moves.map { Programs.name(of: $0.from) }.joined(separator: ", ")). They belong to another owner, and only an administrator can put them back.")
        }
        var words = L("В Корзине \(plural(removal.moves.count, "объект", "объекта", "объектов")), \(removal.freed.fileWords). Место освободится, когда её очистишь.", "\(counted(removal.moves.count, "item", "items")) in the Trash, \(removal.freed.fileWords). The space is free once you empty it.")
        if !removal.stayed.isEmpty { words += L(" На месте осталось: \(removal.stayed.count).", " Left in place: \(removal.stayed.count).") }
        if let problem = removal.problem { words += " " + problem }
        return words
    }
}

// MARK: Apps

private struct AppsTile: View {
    @Bindable var programs: Programs

    var body: some View {
        Tile(title: programs.hasLoaded ? L("установлено \(programs.apps.count)", "\(programs.apps.count) installed") : L("установлено", "installed"), padding: EdgeInsets(top: 12, leading: 6, bottom: 6, trailing: 6), accessory: {
            HStack(spacing: 0) {
                ForEach(Programs.Order.allCases, id: \.self) { order in
                    Button(order.title) { programs.order = order }.buttonStyle(ChoiceButtonStyle(isChosen: programs.order == order))
                        .accessibilityAddTraits(programs.order == order ? .isSelected : [])
                }
            }
        }) {
            let apps = programs.visibleApps
            if apps.isEmpty {
                Text(programs.hasLoaded ? L("Ничего не нашлось", "Nothing found") : L("Смотрю, что установлено…", "Looking at what is installed…")).font(Theme.small).foregroundStyle(Theme.inkMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollList {
                    ForEach(apps) { app in
                        AppRow(app: app, size: programs.sizes[app.path], isSelected: programs.selected?.path == app.path) { Task { await programs.select(app) } }
                    }
                }
            }
        }
    }
}

private struct AppRow: View {
    let app: InstalledApp
    let size: Int64?
    let isSelected: Bool
    let select: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 9) {
                AppIcon(id: app.path, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).font(Theme.body).foregroundStyle(Theme.ink)
                    Text(app.lastUsed.map { L("открывал \($0.agoWords)", "opened \($0.agoWords)") } ?? L("когда открывал, неизвестно", "last opened: unknown")).font(Theme.monoSmall).foregroundStyle(Theme.inkMuted)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                Text(size?.fileWords ?? "…").font(Theme.mono).foregroundStyle(Theme.inkMuted)
            }
            .padding(.horizontal, 8)
            .frame(height: 42)
            .background(isSelected ? Theme.keyHover : isHovered ? Theme.key.opacity(0.7) : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(app.name)
        .accessibilityValue(size?.fileWords ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension Programs.Order {
    var title: String {
        switch self {
        case .size: L("размер", "size")
        case .lastUsed: L("давность", "last used")
        case .name: L("имя", "name")
        }
    }
}

extension Date {
    /// «вчера», «3 недели назад».
    var agoWords: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Language.current.locale
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: min(self, .now), relativeTo: .now)
    }
}

private struct TracesTile: View {
    let programs: Programs
    let showInFinder: (String) -> Void

    var body: some View {
        Tile(title: programs.selected?.name ?? L("что уйдёт", "what will go"), padding: EdgeInsets(top: 14, leading: 8, bottom: 8, trailing: 8), accessory: {
            Text(programs.selected.map { $0.version.map { L("версия \($0)", "version \($0)") } ?? "" } ?? "").font(Theme.title).foregroundStyle(Theme.inkMuted).lineLimit(1).frame(maxWidth: 180, alignment: .trailing)
        }) {
            if programs.selected == nil {
                VStack(spacing: 6) {
                    Text(L("Выбери программу", "Choose an app")).font(Theme.bodyStrong).foregroundStyle(Theme.ink)
                    Text(L("Ricasso найдёт её файлы в папках Библиотеки и уберёт вместе с ней. Только в Корзину, и всё можно вернуть.", "Ricasso finds its files in the Library folders and removes them together. Only to the Trash, and everything can be put back."))
                        .font(Theme.small).foregroundStyle(Theme.inkMuted).multilineTextAlignment(.center).frame(maxWidth: 300)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if programs.isSearching {
                Text(L("Ищу файлы…", "Looking for files…")).font(Theme.small).foregroundStyle(Theme.inkMuted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollList {
                    if let refusal = programs.selected?.refusal {
                        Text(refusal).font(Theme.small).foregroundStyle(Theme.amber).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(EdgeInsets(top: 0, leading: 6, bottom: 8, trailing: 6))
                    }
                    ForEach(programs.traces) { trace in
                        CheckRow(
                            title: trace.path.lastPart, detail: trace.words, isDoubtful: trace.doubt != nil, size: programs.sizes[trace.path],
                            isChosen: programs.isChosen(trace.path), toggle: { programs.toggle([trace.path]) }, show: { showInFinder(trace.path) }
                        )
                    }
                }
            }
        }
    }
}

extension Trace.Kind {
    var title: String {
        switch self {
        case .app: L("программа", "app")
        case .data: L("данные", "data")
        case .container: L("контейнер", "container")
        case .settings: L("настройки", "settings")
        case .cache: L("кэш", "cache")
        case .logs: L("журналы", "logs")
        case .launch: L("автозапуск", "starts at login")
        }
    }
}

// MARK: Leftovers and caches

private struct LeftoversTile: View {
    let programs: Programs
    let showInFinder: (String) -> Void

    var body: some View {
        Tile(title: L("файлы программ, которых уже нет", "files of apps that are gone"), padding: EdgeInsets(top: 14, leading: 8, bottom: 8, trailing: 8), accessory: {
            Text(programs.isSearching ? L("ищу", "looking") : "\(programs.leftovers.count)").font(Theme.title).foregroundStyle(Theme.inkMuted)
        }) {
            if programs.leftovers.isEmpty {
                Text(programs.isSearching ? L("Ищу файлы без хозяев…", "Looking for files without owners…") : L("Хвостов нет, всё чисто.", "No leftovers, all clean.")).font(Theme.small).foregroundStyle(Theme.inkMuted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollList {
                    // Nothing is chosen in advance: a tool without an icon looks exactly the same from here.
                    ForEach(programs.leftovers, id: \.id) { group in
                        let paths = group.traces.map(\.path)
                        CheckRow(
                            title: group.id, detail: L("\(plural(paths.count, "место", "места", "мест")): \(group.traces.kindWords)", "\(counted(paths.count, "place", "places")): \(group.traces.kindWords)"), size: programs.knownSize(of: paths),
                            isChosen: paths.allSatisfy(programs.isChosen), toggle: { programs.toggle(paths) }, show: { showInFinder(paths[0]) }
                        )
                    }
                }
            }
        }
    }
}

private struct CachesTile: View {
    let programs: Programs
    let showInFinder: (String) -> Void

    /// Smaller ones are not worth a line.
    private static let floor: Int64 = 10_000_000

    var body: some View {
        let spots = programs.caches.filter { (programs.sizes[$0.path] ?? 0) >= Self.floor }.sorted { (programs.sizes[$0.path] ?? 0) > (programs.sizes[$1.path] ?? 0) }
        Tile(title: L("соберётся заново", "will be built again"), padding: EdgeInsets(top: 14, leading: 8, bottom: 8, trailing: 8), accessory: {
            Text(programs.size(of: spots.map(\.path)).fileWords).font(Theme.title).foregroundStyle(Theme.inkMuted)
        }) {
            if spots.isEmpty {
                Text(programs.isSearching ? L("Ищу…", "Looking…") : L("Считаю размеры…", "Adding up the sizes…")).font(Theme.small).foregroundStyle(Theme.inkMuted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollList {
                    ForEach(spots) { spot in
                        CheckRow(
                            title: spot.title, detail: spot.note, size: programs.sizes[spot.path], isChosen: programs.isChosen(spot.path),
                            toggle: { programs.toggle([spot.path]) }, show: { showInFinder(spot.path) }
                        )
                    }
                }
            }
        }
    }
}

// MARK: Rows

/// A line with a check mark. The whole line toggles it, a second button shows the thing in Finder.
private struct CheckRow: View {
    let title: String
    let detail: String
    var isDoubtful = false
    let size: Int64?
    let isChosen: Bool
    let toggle: () -> Void
    let show: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    CheckMark(isOn: isChosen)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(Theme.body).foregroundStyle(isChosen ? Theme.ink : Theme.inkMuted).truncationMode(.middle)
                        Text(detail).font(Theme.monoSmall).foregroundStyle(isDoubtful ? Theme.amber : Theme.inkMuted).truncationMode(.middle)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                }
                .padding(.leading, 6)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isChosen ? L("выбрано", "chosen") : L("не выбрано", "not chosen"))
            Button(action: show) { Image(systemName: "magnifyingglass").font(.system(size: 10.5)) }
                .buttonStyle(QuietButtonStyle()).opacity(isHovered ? 1 : 0).help(L("Показать в Finder", "Show in Finder")).accessibilityLabel(L("Показать в Finder: \(title)", "Show in Finder: \(title)"))
            Text(size?.fileWords ?? "…").font(Theme.mono).foregroundStyle(isChosen ? Theme.ink : Theme.inkMuted).frame(width: 76, alignment: .trailing).padding(.trailing, 8)
        }
        .frame(height: 40)
        .background(Theme.key.opacity(isHovered ? 0.7 : 0), in: RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

private struct CheckMark: View {
    let isOn: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        shape.fill(isOn ? Theme.accent : Theme.well)
            .overlay(shape.strokeBorder(isOn ? .clear : Theme.lineStrong, lineWidth: 1))
            .overlay { if isOn { Image(systemName: "checkmark").font(.system(size: 8, weight: .black)).foregroundStyle(Theme.onAccent) } }
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }
}

private struct Footer: View {
    let programs: Programs

    var body: some View {
        HStack(spacing: 12) {
            Text(words).font(Theme.mono).foregroundStyle(Theme.inkMuted).lineLimit(1)
            Spacer()
            Button { Task { await programs.removeChosen() } } label: {
                Text(programs.isWorking ? L("Убираю…", "Removing…") : title).font(Theme.bodyStrong).padding(.horizontal, 16).frame(height: 32)
            }
            .buttonStyle(KeyButtonStyle(tone: programs.chosen.isEmpty ? .plain : .alert))
            .disabled(programs.chosen.isEmpty || programs.isWorking)
        }
        .frame(height: 32)
    }

    private var title: String {
        if programs.chosen.isEmpty { return L("В Корзину", "Move to Trash") }
        // Some sizes are still being found, others macOS keeps to itself.
        let size = programs.isChosenSizeWhole ? programs.chosenSize.fileWords : L("больше \(programs.chosenSize.fileWords)", "more than \(programs.chosenSize.fileWords)")
        return programs.hasToClose ? L("Закрыть и в Корзину, \(size)", "Quit and move to Trash, \(size)") : L("В Корзину, \(size)", "Move to Trash, \(size)")
    }

    private var words: String {
        if programs.chosen.isEmpty { return L("ничего не выбрано", "nothing is chosen") }
        let count = L("выбрано \(plural(programs.chosen.count, "объект", "объекта", "объектов"))", "\(counted(programs.chosen.count, "item", "items")) chosen")
        let isForEverybody = programs.section == .apps && programs.selected.map { $0.isForEverybody && programs.isChosen($0.path) } == true
        return isForEverybody ? count + L(", программа уйдёт у всех учёток этого Mac", ", the app goes for every account of this Mac") : count
    }
}

extension Programs {
    /// `nil` until at least one of the sizes is there.
    func knownSize(of paths: [String]) -> Int64? { paths.contains { sizes[$0] != nil } ? size(of: paths) : nil }
}

extension Trace {
    /// «настройки в ~/Library/Preferences», or the reason to think twice.
    var words: String {
        switch doubt {
        case nil: "\(kind.title) \(path.folderWords)"
        case .resemblance: L("похоже только по имени, проверь", "only the name is alike, have a look")
        case .shared(let other): other.hasPrefix("/") ? L("нужно и копии \(other.folderWords)", "also used by the copy \(other.folderWords)") : L("нужно и программе \(other)", "also used by \(other)")
        case .precious: L("внутри могут быть твои данные, проверь", "your data may be inside, have a look")
        }
    }
}

extension [Trace] {
    /// «кэш, настройки».
    var kindWords: String { Trace.Kind.allCases.filter { kind in contains { $0.kind == kind } }.map(\.title).joined(separator: ", ") }
}

extension String {
    var lastPart: String { split(separator: "/").last.map(String.init) ?? self }

    /// `в ~/Library/Caches`. The home folder is always the same, so it is a tilde.
    var folderWords: String {
        let folder = (self as NSString).deletingLastPathComponent
        let parts = folder.split(separator: "/")
        let isHome = parts.first == "Users" && parts.count > 1
        return L("в ", "in ") + (isHome ? "~" + parts.dropFirst(2).map { "/" + $0 }.joined() : folder)
    }
}
