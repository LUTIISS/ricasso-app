import RicassoCore
import SwiftUI

/// The window: everything the panel has, and the pages that need more room.
public struct MainView: View {
    let model: AppModel
    let settings: SettingsActions
    let navigation: Navigation
    @State private var dropdown = Dropdown()

    public static let size = CGSize(width: 960, height: 620)
    public static let smallest = CGSize(width: 900, height: 560)

    public init(model: AppModel, settings: SettingsActions, navigation: Navigation) {
        self.model = model
        self.settings = settings
        self.navigation = navigation
    }

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(navigation: navigation, version: settings.version)
            Rectangle().fill(Theme.line).frame(width: 1)
            page
                .padding(EdgeInsets(top: 22, leading: 16, bottom: 16, trailing: 16))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: Self.smallest.width, minHeight: Self.smallest.height)
        .hostsDropdown(dropdown)
        .onChange(of: navigation.page) { dropdown.close() }
        // The window moves by its glass. Not by everything in it: a click with the smallest slip of the hand would drag the
        // window along, and a fader would take it for a walk.
        .background(Glass(radius: nil).contentShape(Rectangle()).gesture(WindowDragGesture()))
        // The glass reaches under the title bar, which has no color of its own.
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
        .id(model.preferences.values.language)
    }

    @ViewBuilder private var page: some View {
        switch navigation.page {
        case .overview: OverviewPage(model: model)
        case .load: LoadPage(model: model)
        case .battery: BatteryPage(gauges: model.gauges, monitor: model.monitor)
        case .programs: ProgramsPage(programs: model.programs, monitor: model.monitor, actions: model.actions)
        case .settings: SettingsPage(preferences: model.preferences, actions: settings)
        }
    }
}

private struct Sidebar: View {
    let navigation: Navigation
    let version: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 9) {
                KnifeMark().frame(width: 36, height: 26)
                Text("ricasso").font(.system(size: 14, weight: .medium, design: .monospaced)).foregroundStyle(Theme.ink)
            }
            .padding(EdgeInsets(top: 0, leading: 10, bottom: 16, trailing: 0))
            .accessibilityHidden(true)
            ForEach(Array(Page.allCases.enumerated()), id: \.element) { index, page in
                SidebarRow(page: page, number: index + 1, isOpen: navigation.page == page) { navigation.page = page }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
            Spacer()
            Text(version).font(Theme.monoSmall).foregroundStyle(Theme.inkMuted).padding(.leading, 10).accessibilityLabel(L("Версия \(version)", "Version \(version)"))
        }
        // The buttons of the window live above.
        .padding(EdgeInsets(top: 52, leading: 10, bottom: 14, trailing: 10))
        .frame(width: 176)
        .frame(maxHeight: .infinity)
    }
}

private struct SidebarRow: View {
    let page: Page
    let number: Int
    let isOpen: Bool
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.key, style: .continuous)
        Button(action: open) {
            HStack(spacing: 9) {
                Image(systemName: page.symbol).font(.system(size: 12, weight: .medium)).frame(width: 18)
                Text(page.title).font(.system(size: 12.5, design: .monospaced))
                Spacer(minLength: 0)
                Text("⌘\(number)").font(.system(size: 10)).foregroundStyle(Theme.inkMuted).opacity(isHovered || isOpen ? 1 : 0)
            }
            .foregroundStyle(isOpen ? Theme.ink : Theme.inkMuted)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(isOpen ? Theme.lit : isHovered ? Theme.key : .clear, in: shape)
            .overlay(shape.strokeBorder(Theme.accent.opacity(isOpen ? 0.5 : 0), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(Theme.hover, value: isHovered)
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

/// The panel once more, and the slow facts in full instead of the line at the bottom.
private struct OverviewPage: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: Theme.Space.gap) {
            Dashboard(model: model, isSpacious: true)
            HStack(spacing: Theme.Space.gap) {
                if let battery = model.gauges.battery {
                    Button { model.actions.openPage(.battery) } label: { BatteryCard(report: battery) }.buttonStyle(CardButtonStyle())
                        .accessibilityLabel(L("Батарея", "Battery"))
                        .accessibilityValue("\(battery.level.percent), \(battery.words)")
                }
                if let disk = model.gauges.disk {
                    Button { model.actions.openPage(.programs) } label: { DiskCard(disk: disk) }.buttonStyle(CardButtonStyle())
                        .accessibilityLabel(L("Диск", "Disk"))
                        .accessibilityValue(L("свободно \(disk.free.fileWords)", "\(disk.free.fileWords) free"))
                }
            }
            .frame(height: 108)
            .padding(.top, 5)
        }
        .task {
            while !Task.isCancelled {
                if model.monitor.isWatched { model.gauges.refresh() }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}

/// The tile inside already has a surface and a frame.
private struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private struct BatteryCard: View {
    let report: BatteryReport

    var body: some View {
        Tile(title: L("батарея", "battery"), accessory: { Text(report.words).font(Theme.title).foregroundStyle(Theme.inkMuted) }) {
            VStack(alignment: .leading, spacing: 9) {
                Readout(value: "\(report.level)", unit: "%")
                CellBar(value: Double(report.level) / 100, cellSize: CGSize(width: 6, height: 9))
                Spacer(minLength: 0)
                Text(L("\(plural(report.cycles, "цикл", "цикла", "циклов")), ёмкость \(Int((report.health * 100).rounded())) %", "\(counted(report.cycles, "cycle", "cycles")), capacity \(Int((report.health * 100).rounded()))%"))
                    .font(Theme.mono).foregroundStyle(Theme.inkMuted)
            }
        }
    }
}

private struct DiskCard: View {
    let disk: Volume

    var body: some View {
        Tile(title: L("диск", "disk"), accessory: { Text(disk.name).font(Theme.title).foregroundStyle(Theme.inkMuted) }) {
            VStack(alignment: .leading, spacing: 9) {
                Readout(value: disk.free.fileWords.numberPart, unit: L("\(disk.free.fileWords.unitPart) свободно", "\(disk.free.fileWords.unitPart) free"))
                CellBar(value: disk.share, color: disk.isTight ? Theme.amber : Theme.accent, cellSize: CGSize(width: 6, height: 9))
                Spacer(minLength: 0)
                Text(disk.isTight ? L("тесно: загляни в программы", "tight: have a look at apps") : L("занято \((disk.total - disk.free).fileWords) из \(disk.total.fileWords)", "\((disk.total - disk.free).fileWords) of \(disk.total.fileWords) used"))
                    .font(Theme.mono).foregroundStyle(disk.isTight ? Theme.amber : Theme.inkMuted)
            }
        }
    }
}

/// A big number with its unit next to it.
struct Readout: View {
    let value: String
    var unit = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value).font(Theme.number).foregroundStyle(Theme.ink)
            Text(unit).font(Theme.mono).foregroundStyle(Theme.inkMuted)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

extension Volume {
    /// macOS slows down when there is nowhere to put the swap.
    var isTight: Bool { share > 0.93 }
}

extension String {
    /// `18,2 ГБ` is shown as a big number and a small unit.
    var numberPart: String { split(separator: " ").first.map(String.init) ?? self }
    var unitPart: String { split(separator: " ").dropFirst().joined(separator: " ") }
}
