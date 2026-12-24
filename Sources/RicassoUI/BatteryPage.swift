import RicassoCore
import SwiftUI

/// The battery: how full, how worn, and how that changes over the months.
struct BatteryPage: View {
    let gauges: Gauges
    let monitor: Monitor

    var body: some View {
        Group {
            if let report = gauges.battery {
                VStack(spacing: Theme.Space.gap + 5) {
                    HStack(spacing: Theme.Space.gap) {
                        charge(report)
                        health(report)
                        cycles(report)
                    }
                    .frame(height: 158)
                    HStack(spacing: Theme.Space.gap) {
                        now(report).frame(width: 300)
                        HistoryTile(log: gauges.log)
                    }
                }
            } else {
                Text(L("В этом Mac нет батареи.", "This Mac has no battery.")).font(Theme.body).foregroundStyle(Theme.inkMuted).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            while !Task.isCancelled {
                if monitor.isWatched { gauges.refresh() }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func charge(_ report: BatteryReport) -> some View {
        meter(L("заряд", "charge"), note: report.isCharging ? L("заряжается", "charging") : report.isPluggedIn ? L("от сети", "plugged in") : L("от батареи", "on battery"), value: "\(report.level)", unit: "%",
              share: Double(report.level) / 100, color: report.level <= 20 && !report.isPluggedIn ? Theme.amber : Theme.accent,
              detail: L("\(report.charge.formatted(.number.grouping(.never))) из \(report.fullCharge.formatted(.number.grouping(.never))) мА·ч", "\(report.charge.formatted(.number.grouping(.never))) of \(report.fullCharge.formatted(.number.grouping(.never))) mAh"), words: report.words)
    }

    private func health(_ report: BatteryReport) -> some View {
        meter(L("ёмкость", "capacity"), note: report.condition.words, value: "\(Int((report.health * 100).rounded()))", unit: "%", share: report.health,
              color: report.condition == .worn ? Theme.amber : Theme.accent,
              detail: L("\(report.fullCharge.formatted(.number.grouping(.never))) из \(report.designCharge.formatted(.number.grouping(.never))) мА·ч", "\(report.fullCharge.formatted(.number.grouping(.never))) of \(report.designCharge.formatted(.number.grouping(.never))) mAh"),
              words: report.verdict.map { L("macOS считает: \($0.capacity.percent)", "macOS says \($0.capacity.percent)") } ?? L("столько осталось от новой", "what is left of a new one"))
    }

    private func cycles(_ report: BatteryReport) -> some View {
        let share = Double(report.cycles) / Double(max(report.designCycles, 1))
        return meter(L("циклы", "cycles"), note: L("\(share.percent) срока", "\(share.percent) of its life"), value: "\(report.cycles)", unit: L("из \(report.designCycles)", "of \(report.designCycles)"), share: share,
                     color: share >= 1 ? Theme.amber : Theme.accent, detail: L("цикл: один полный заряд", "a cycle is one full charge"), words: L("Apple обещает \(report.designCycles)", "Apple promises \(report.designCycles)"))
    }

    private func meter(_ title: String, note: String, value: String, unit: String, share: Double, color: Color, detail: String, words: String) -> some View {
        Tile(title: title, accessory: { Text(note).font(Theme.title).foregroundStyle(Theme.inkMuted) }) {
            VStack(alignment: .leading, spacing: 10) {
                Readout(value: value, unit: unit)
                CellBar(value: share, color: color, cellSize: CGSize(width: 6, height: 12))
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(detail).foregroundStyle(Theme.ink)
                    Text(words).foregroundStyle(Theme.inkMuted)
                }
                .font(Theme.mono)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
        }
    }

    private func now(_ report: BatteryReport) -> some View {
        Tile(title: L("сейчас", "now")) {
            VStack(spacing: 0) {
                fact(L("температура", "temperature"), report.celsius.map { "\($0.oneDigit)°" }, isWorrying: (report.celsius ?? 0) >= 40)
                fact(L("напряжение", "voltage"), L("\(report.volts.oneDigit) В", "\(report.volts.oneDigit) V"))
                fact(L("батарея", "battery"), flow(report))
                fact(L("весь Mac", "whole Mac"), report.systemWatts.map { L("\($0.oneDigit) Вт", "\($0.oneDigit) W") })
                fact(L("зарядка", "charger"), report.adapter.map { L("\($0.watts) Вт, \($0.volts.oneDigit) В", "\($0.watts) W, \($0.volts.oneDigit) V") })
                fact(L("осталось", "time left"), report.minutesLeft.map(BatteryReport.time))
                Spacer(minLength: 0)
            }
        }
    }

    private func flow(_ report: BatteryReport) -> String {
        abs(report.batteryWatts) < 0.05 ? L("отдыхает", "idle") : L("\(report.batteryWatts > 0 ? "берёт" : "отдаёт") \(abs(report.batteryWatts).oneDigit) Вт", "\(report.batteryWatts > 0 ? "takes" : "gives") \(abs(report.batteryWatts).oneDigit) W")
    }

    private func fact(_ name: String, _ value: String?, isWorrying: Bool = false) -> some View {
        HStack {
            Text(name).foregroundStyle(Theme.inkMuted)
            Spacer()
            Text(value ?? "–").foregroundStyle(isWorrying ? Theme.amber : Theme.ink)
        }
        .font(Theme.mono)
        .frame(height: 30)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.5)).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("\(name): \(value ?? "неизвестно")", "\(name): \(value ?? "unknown")"))
        .accessibilityAddTraits(.isStaticText)
    }
}

/// The capacity day by day. A battery ages over years, so a single day says little.
private struct HistoryTile: View {
    let log: BatteryLog

    var body: some View {
        Tile(title: L("история", "history"), accessory: { Text(L(plural(log.entries.count, "день", "дня", "дней"), counted(log.entries.count, "day", "days"))).font(Theme.title).foregroundStyle(Theme.inkMuted) }) {
            if log.entries.count < 2 {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("Первая запись сделана", "The first entry is made")).font(Theme.bodyStrong).foregroundStyle(Theme.ink)
                    Text(L("Раз в день Ricasso записывает ёмкость и циклы. Через пару недель здесь будет видно, как стареет батарея.", "Once a day Ricasso writes down the capacity and the cycles. In a couple of weeks you will see here how the battery ages."))
                        .font(Theme.small).foregroundStyle(Theme.inkMuted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 300, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, 6)
            } else {
                VStack(spacing: 8) {
                    HealthGraph(entries: log.entries)
                    HStack {
                        caption(log.entries.first)
                        Spacer()
                        caption(log.entries.last)
                    }
                }
            }
        }
    }

    @ViewBuilder private func caption(_ entry: BatteryLog.Entry?) -> some View {
        if let entry {
            Text("\(entry.date.formatted(.dateTime.day().month(.abbreviated).year().locale(Language.current.locale))): \(entry.health.percent)")
                .font(Theme.monoSmall).foregroundStyle(Theme.inkMuted)
        }
    }
}

/// From 100 percent at the top to 70 at the bottom: below 80 Apple replaces the battery.
private struct HealthGraph: View {
    let entries: [BatteryLog.Entry]

    private static let lowest = 0.7

    var body: some View {
        Canvas { context, size in
            guard let first = entries.first?.date, let last = entries.last?.date, last > first else { return }
            let points = entries.map { entry in
                CGPoint(x: entry.date.timeIntervalSince(first) / last.timeIntervalSince(first) * (size.width - 6) + 3, y: height(entry.health, in: size))
            }
            for mark in [1.0, 0.9, 0.8] {
                let y = height(mark, in: size)
                context.stroke(Path { $0.move(to: CGPoint(x: 34, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                               with: .color(mark == 0.8 ? Theme.amber.opacity(0.35) : Theme.line), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                context.draw(Text("\(Int(mark * 100))").font(Theme.monoSmall).foregroundStyle(Theme.inkMuted), at: CGPoint(x: 0, y: y), anchor: .leading)
            }
            context.stroke(Path { $0.addLines(points) }, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let point = points.last { context.fill(Path(ellipseIn: CGRect(origin: point, size: .zero).insetBy(dx: -3.5, dy: -3.5)), with: .color(Theme.ink)) }
        }
        .accessibilityElement()
        .accessibilityLabel(L("Ёмкость по дням: была \(entries.first?.health.percent ?? ""), теперь \(entries.last?.health.percent ?? "")", "Capacity day by day: it was \(entries.first?.health.percent ?? ""), now it is \(entries.last?.health.percent ?? "")"))
        .accessibilityAddTraits(.isStaticText)
    }

    private func height(_ health: Double, in size: CGSize) -> CGFloat {
        let share = (min(max(health, Self.lowest), 1) - Self.lowest) / (1 - Self.lowest)
        return 8 + (1 - share) * (size.height - 16)
    }
}

extension BatteryReport.Condition {
    var words: String {
        switch self {
        case .fresh: L("как новая", "like new")
        case .normal: L("в порядке", "fine")
        case .worn: L("пора менять", "worn out")
        }
    }
}

extension Double {
    /// 12,4.
    var oneDigit: String { formatted(.number.precision(.fractionLength(0...1)).locale(Language.current.locale)) }
}
