import RicassoCore
import SwiftUI

/// The load in detail: five graphs, who causes it, and who is frozen.
struct LoadPage: View {
    let model: AppModel

    var body: some View {
        let samples = model.monitor.samples
        let latest = model.monitor.latest
        VStack(spacing: Theme.Space.gap + 5) {
            HStack(spacing: Theme.Space.gap) {
                GraphTile(title: L("процессор", "processor"), value: latest?.processor.percent, note: model.monitor.temperature.map { "\(Int($0.rounded()))°" } ?? "", values: samples.map(\.processor), color: Theme.accent)
                GraphTile(title: L("графика", "graphics"), value: latest?.graphics?.percent, note: "", values: samples.map { $0.graphics ?? 0 }, color: Theme.teal)
                MemoryTile(memory: latest?.memory, values: samples.map(\.memory.share))
            }
            .frame(height: 168)
            HStack(spacing: Theme.Space.gap) {
                FlowTile(title: L("сеть", "network"), flows: samples.map(\.network), floor: 200_000)
                FlowTile(title: L("диск", "disk"), flows: samples.map(\.disk), floor: 2_000_000)
            }
            .frame(height: 104)
            HStack(spacing: Theme.Space.gap) {
                ConsumersTile(consumers: model.consumers, load: latest?.processor ?? 0)
                WarmUpTile(warmUp: model.warmUp).frame(width: 250)
            }
        }
        .task {
            model.consumers.forget()
            while !Task.isCancelled {
                // A window that is hidden, minimized or covered is not worth a look at a thousand processes.
                if model.monitor.isWatched {
                    await model.consumers.look()
                    model.warmUp.refresh()
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

private struct GraphTile: View {
    let title: String
    let value: String?
    let note: String
    let values: [Double]
    let color: Color

    var body: some View {
        Tile(title: title, accessory: { Text(note).font(Theme.title).foregroundStyle(Theme.inkMuted) }) {
            VStack(alignment: .leading, spacing: 8) {
                Readout(value: value ?? "–")
                DotGraph(values: values, color: color)
            }
        }
    }
}

private struct MemoryTile: View {
    let memory: Vitals.Memory?
    let values: [Double]

    var body: some View {
        Tile(title: L("память", "memory"), accessory: { Text(pressure.words).font(Theme.title).foregroundStyle(pressure.color ?? Theme.inkMuted) }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Readout(value: memory?.used.memoryWords.numberPart ?? "–", unit: memory.map { L("из \($0.total.memoryWords)", "of \($0.total.memoryWords)") } ?? "")
                    Spacer(minLength: 0)
                    if let swap = memory?.swap, swap > 0 {
                        Text(L("подкачка \(swap.memoryWords)", "swap \(swap.memoryWords)")).font(Theme.monoSmall).foregroundStyle(Theme.inkMuted).lineLimit(1)
                            .help(L("Столько памяти macOS вынесла на диск. Когда подкачки много, Mac начинает думать.", "This much memory macOS has moved to the disk. With a lot of swap the Mac gets slow."))
                    }
                }
                DotGraph(values: values, color: pressure.color ?? Theme.violet)
            }
        }
    }

    private var pressure: Vitals.Pressure { memory?.pressure ?? .normal }
}

extension Vitals.Pressure {
    var words: String {
        switch self {
        case .normal: L("хватает", "enough")
        case .warning: L("тесновато", "getting tight")
        case .critical: L("не хватает", "too little")
        }
    }

    /// `nil` when there is nothing to worry about.
    var color: Color? {
        switch self {
        case .normal: nil
        case .warning: Theme.amber
        case .critical: Theme.alert
        }
    }
}

/// Two streams on one scale. The scale follows the fastest moment on the screen.
private struct FlowTile: View {
    let title: String
    let flows: [Vitals.Flow]
    /// Below this speed the graph would only show noise.
    let floor: Double

    /// As many as fit into the graph. A peak that has left it says nothing any more.
    private static let shown = 70

    var body: some View {
        let flows = flows.suffix(Self.shown)
        let peak = flows.flatMap { [$0.incoming, $0.outgoing] }.max() ?? 0
        Tile(title: title, accessory: { Text(L("пик \(peak.speedWords)", "peak \(peak.speedWords)")).font(Theme.title).foregroundStyle(Theme.inkMuted) }) {
            VStack(spacing: 8) {
                stream(flows.map(\.incoming), isIncoming: true, scale: max(peak, floor))
                stream(flows.map(\.outgoing), isIncoming: false, scale: max(peak, floor))
            }
        }
    }

    private func stream(_ values: [Double], isIncoming: Bool, scale: Double) -> some View {
        HStack(spacing: 12) {
            Speed(value: values.last ?? 0, isIncoming: isIncoming).frame(width: 92, alignment: .leading)
            DotGraph(values: values.map { $0 / scale }, color: isIncoming ? Theme.accent : Theme.teal)
        }
    }
}

private struct ConsumersTile: View {
    @Bindable var consumers: Consumers
    /// What the graph above shows right now.
    let load: Double

    private static let rowHeight: CGFloat = 26

    var body: some View {
        Tile(title: L("кто занимает", "who uses it"), accessory: {
            HStack(spacing: 2) {
                order(L("память", "memory"), .memory)
                order(L("процессор", "processor"), .processor)
            }
        }) {
            GeometryReader { area in
                let rest = consumers.order == .processor ? consumers.unexplained(of: load) : 0
                let hasRest = rest >= 0.01
                let shown = consumers.top(max(Int(area.size.height / Self.rowHeight) - (hasRest ? 1 : 0), 1))
                let top = max(shown.map(share).max() ?? 0, rest)
                VStack(spacing: 0) {
                    ForEach(shown) { consumer in
                        ConsumerRow(consumer: consumer, value: value(consumer), part: top > 0 ? share(consumer) / top : 0).frame(height: Self.rowHeight)
                    }
                    if hasRest {
                        // Without this line the list would not add up to the graph.
                        ConsumerRow(
                            consumer: Consumer(id: "rest", name: L("ядро и мелкие процессы", "kernel and small processes"), owner: .system, processor: rest, memory: 0), value: rest.finePercent, part: rest / top
                        )
                        .frame(height: Self.rowHeight)
                    }
                }
                // The order changes every few seconds. Rows that slide can be followed, rows that jump cannot.
                .animation(Theme.snap, value: shown.map(\.id))
            }
        }
    }

    private func order(_ title: String, _ order: Consumers.Order) -> some View {
        Button(title) { consumers.order = order }
            .buttonStyle(ChoiceButtonStyle(isChosen: consumers.order == order))
            .accessibilityAddTraits(consumers.order == order ? .isSelected : [])
    }

    private func share(_ consumer: Consumer) -> Double { consumers.order == .memory ? Double(consumer.memory) : consumer.processor }
    private func value(_ consumer: Consumer) -> String { consumers.order == .memory ? consumer.memory.memoryWords : consumer.processor.finePercent }
}

private struct ConsumerRow: View {
    let consumer: Consumer
    let value: String
    let part: Double

    var body: some View {
        HStack(spacing: 9) {
            if let path = consumer.appPath {
                AppIcon(id: path, size: 16)
            } else {
                Image(systemName: "gearshape.2").font(.system(size: 9.5)).foregroundStyle(Theme.inkMuted).frame(width: 16)
            }
            HStack(spacing: 6) {
                Text(consumer.name).font(Theme.body).foregroundStyle(Theme.ink)
                if let words { Text(words).font(Theme.monoSmall).foregroundStyle(Theme.inkMuted) }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            CellBar(value: part, cells: 16)
            Text(value).font(Theme.mono).foregroundStyle(Theme.ink).frame(width: 66, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([consumer.name, words, value].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isStaticText)
    }

    private var words: String? {
        switch consumer.owner {
        case .me: nil
        case .anotherAccount: L("другая учётка", "other account")
        case .system: "macOS"
        }
    }
}

private struct WarmUpTile: View {
    let warmUp: WarmUp

    var body: some View {
        Tile(title: L("разогрев", "warm-up"), accessory: {
            Text(warmUp.words).font(Theme.title).foregroundStyle(warmUp.frozen.isEmpty ? Theme.inkMuted : Theme.accent).lineLimit(1).frame(maxWidth: 150, alignment: .trailing)
        }) {
            VStack(alignment: .leading, spacing: 8) {
                if warmUp.frozen.isEmpty {
                    Text(L("Когда память кончается, macOS останавливает программы, и окно перестаёт отвечать. Ricasso скажет, кто замёрз, и разбудит, ничего не закрывая.", "When memory runs out, macOS stops apps, and their windows no longer answer. Ricasso says who is frozen and wakes them without closing anything."))
                        .font(Theme.small).foregroundStyle(Theme.inkMuted).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(warmUp.frozen.prefix(4), id: \.self) { app in
                        HStack(spacing: 8) {
                            AppIcon(id: app.bundleID, size: 18).saturation(0.2)
                            Text(app.name).font(Theme.body).foregroundStyle(Theme.ink).lineLimit(1)
                            Spacer(minLength: 4)
                            Button(L("разбудить", "wake")) { warmUp.wakeUp(app) }.buttonStyle(QuietButtonStyle()).accessibilityLabel(L("Разбудить \(app.name)", "Wake \(app.name)"))
                        }
                    }
                }
                Spacer(minLength: 0)
                Button(action: warmUp.wakeAll) {
                    Text(warmUp.frozen.isEmpty ? L("Проверить", "Check") : L("Разбудить всех", "Wake them all")).font(Theme.bodyStrong).frame(maxWidth: .infinity).frame(height: 30)
                }
                .buttonStyle(KeyButtonStyle(tone: warmUp.frozen.isEmpty ? .plain : .accent))
            }
        }
        .modifier(ForgetsOutcome(warmUp: warmUp))
    }
}

/// What the last press did is news for a few seconds.
struct ForgetsOutcome: ViewModifier {
    let warmUp: WarmUp

    func body(content: Content) -> some View {
        content.task(id: warmUp.outcome) {
            guard warmUp.outcome != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { warmUp.forgetOutcome() }
        }
    }
}

/// One of a few words, the chosen one lit.
struct ChoiceButtonStyle: ButtonStyle {
    let isChosen: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.title)
            .foregroundStyle(isChosen ? Theme.accent : Theme.inkMuted)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension Double {
    /// 37 %.
    var percent: String { Int((self * 100).rounded()).percent }
    /// 3,4 %. Most of the apps take less than one.
    var finePercent: String { (self * 100).formatted(.number.precision(.fractionLength(1)).locale(Language.current.locale)) + L(" %", "%") }
}
