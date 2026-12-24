import RicassoCore
import SwiftUI

/// How busy the Mac is: three graphs and two flows.
struct VitalsTile: View {
    let monitor: Monitor

    var body: some View {
        Tile(title: L("нагрузка", "load"), accessory: {
            if let degrees = monitor.temperature {
                Text("\(Int(degrees.rounded()))°").font(Theme.title).foregroundStyle(degrees >= 95 ? Theme.amber : Theme.inkMuted)
                    .accessibilityLabel(L("Температура \(Int(degrees.rounded())) градусов", "Temperature \(Int(degrees.rounded())) degrees"))
            }
        }) {
            VStack(alignment: .leading, spacing: 9) {
                graph("cpu", monitor.samples.map(\.processor), Theme.accent, percent(monitor.latest?.processor))
                graph("gpu", monitor.samples.map { $0.graphics ?? 0 }, Theme.teal, percent(monitor.latest?.graphics))
                graph("mem", monitor.samples.map(\.memory.share), pressureColor, monitor.latest?.memory.used.memoryWords ?? "")
                flow("net", monitor.latest?.network)
                flow("ssd", monitor.latest?.disk)
            }
        }
    }

    private var pressureColor: Color {
        switch monitor.latest?.memory.pressure {
        case .critical: Theme.alert
        case .warning: Theme.amber
        default: Theme.violet
        }
    }

    private func percent(_ value: Double?) -> String { value.map(\.percent) ?? "" }

    private func graph(_ name: String, _ values: [Double], _ color: Color, _ value: String) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            Text(name).font(Theme.mono).foregroundStyle(Theme.inkMuted).frame(width: 24, alignment: .leading)
            DotGraph(values: values, color: color)
            Text(value).font(Theme.mono).foregroundStyle(Theme.ink).frame(width: 58, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(value)")
        .accessibilityAddTraits(.isStaticText)
    }

    private func flow(_ name: String, _ flow: Vitals.Flow?) -> some View {
        HStack(spacing: 10) {
            Text(name).font(Theme.mono).foregroundStyle(Theme.inkMuted).frame(width: 24, alignment: .leading)
            Speed(value: flow?.incoming ?? 0, isIncoming: true).frame(maxWidth: .infinity, alignment: .leading)
            Speed(value: flow?.outgoing ?? 0, isIncoming: false).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// How fast something flows in or out.
struct Speed: View {
    let value: Double
    let isIncoming: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isIncoming ? "arrow.down" : "arrow.up").font(.system(size: 8, weight: .bold))
                .accessibilityLabel(isIncoming ? L("приходит", "comes in") : L("уходит", "goes out"))
            Text(value.speedWords).font(Theme.monoSmall).lineLimit(1)
        }
        .foregroundStyle(isIncoming ? Theme.ink : Theme.inkMuted)
    }
}

/// The line at the very bottom, as in a terminal multiplexer: the slow facts, and the ways out.
struct StatusBar: View {
    let gauges: Gauges
    let actions: AppActions

    var body: some View {
        HStack(spacing: 12) {
            if let battery = gauges.battery {
                Button(action: { actions.openPage(.battery) }) {
                    HStack(spacing: 7) {
                        CellBar(value: Double(battery.level) / 100, cells: 10, color: battery.level <= 20 && !battery.isPluggedIn ? Theme.amber : Theme.accent)
                        Text(battery.level.percent).foregroundStyle(Theme.ink)
                        Text(L(plural(battery.cycles, "цикл", "цикла", "циклов"), counted(battery.cycles, "cycle", "cycles")))
                        Text(L("ёмкость \(Int((battery.health * 100).rounded())) %", "capacity \(Int((battery.health * 100).rounded()))%")).foregroundStyle(battery.condition == .worn ? Theme.amber : Theme.inkMuted)
                    }
                }
                .buttonStyle(QuietButtonStyle())
                .help(battery.words)
                divider
            }
            if let disk = gauges.disk {
                Button(action: { actions.openPage(.programs) }) {
                    HStack(spacing: 7) {
                        CellBar(value: disk.share, cells: 10, color: disk.share > 0.93 ? Theme.amber : Theme.accent)
                        Text(L("свободно \(disk.free.fileWords)", "\(disk.free.fileWords) free"))
                    }
                }
                .buttonStyle(QuietButtonStyle())
                .help(disk.name)
            }
            Spacer(minLength: 0)
            Button(L("окно", "window"), action: { actions.openPage(nil) }).buttonStyle(QuietButtonStyle())
            QuietMenu(name: L("Настройки и выход", "Settings and quit"), groups: {
                [
                    ChoiceGroup(choices: [Choice(title: L("Настройки", "Settings"), symbol: "gearshape") { actions.openPage(.settings) }]),
                    ChoiceGroup(choices: [Choice(title: L("Выйти из Ricasso", "Quit Ricasso"), symbol: "power", perform: actions.quit)]),
                ]
            }) { Text(L("меню", "menu")) }
        }
        .padding(.horizontal, 5)
        .frame(height: 24)
    }

    private var divider: some View { Rectangle().fill(Theme.line).frame(width: 1, height: 12) }
}
