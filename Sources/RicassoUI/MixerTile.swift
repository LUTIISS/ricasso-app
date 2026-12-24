import RicassoCore
import SwiftUI

struct MixerTile: View {
    let mixer: Mixer
    let allowCapture: () -> Void
    let openSettings: () -> Void

    /// Six strips fit next to the output. More of them are reached by scrolling.
    static let stripWidth: CGFloat = 49

    var body: some View {
        Tile(title: L("звук", "sound"), padding: EdgeInsets(top: 14, leading: 8, bottom: 9, trailing: 8), accessory: {
            HStack(spacing: 0) {
                if let problem = mixer.problem { TroubleMark(text: problem) }
                DeviceMenu(
                    label: L("Куда идёт звук", "Where the sound goes"), selected: mixer.output?.name ?? L("нет выхода", "no output"), devices: mixer.outputs, selectedID: mixer.output?.id,
                    choose: mixer.chooseOutput
                )
            }
        }) {
            HStack(alignment: .top, spacing: 0) {
                apps.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                Rectangle().fill(Theme.line).frame(width: 1).padding(.horizontal, 7).padding(.vertical, 4)
                OutputStrip(mixer: mixer).frame(width: Self.stripWidth)
            }
        }
    }

    @ViewBuilder private var apps: some View {
        if mixer.needsPermission {
            PermissionCard(isDenied: mixer.permission == .denied, allow: allow, dismiss: mixer.dismissPermission)
        } else if mixer.channels.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Пока тихо", "Quiet for now")).font(Theme.bodyStrong).foregroundStyle(Theme.ink)
                Text(L("Программа появится здесь, как только заиграет.", "An app shows up here as soon as it plays.")).font(Theme.small).foregroundStyle(Theme.inkMuted)
            }
            .frame(maxWidth: 180, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, 6)
        } else {
            ViewThatFits(in: .horizontal) {
                strips
                ScrollView(.horizontal) { strips }
                    .scrollIndicators(.never)
                    // A cut-off fader would look like a mistake, a fading one says that there is more.
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
            }
        }
    }

    /// macOS asks only once. After a refusal the way leads through System Settings.
    private func allow() {
        if mixer.permission == .denied { openSettings() } else { allowCapture() }
    }

    private var strips: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(mixer.channels) { channel in
                ChannelStrip(channel: channel, mixer: mixer).frame(width: Self.stripWidth)
            }
        }
    }
}

struct ChannelStrip: View {
    let channel: Mixer.Channel
    let mixer: Mixer

    var body: some View {
        VStack(spacing: 5) {
            Percent(value: channel.volume, isMuted: channel.isMuted)
            Fader(name: channel.name, value: channel.volume, isMuted: channel.isMuted) { mixer.setVolume($0, for: channel.id) }
            Button { mixer.toggleMute(channel.id) } label: {
                AppIcon(id: channel.id, size: 22)
                    .saturation(channel.isMuted ? 0 : 1)
                    .opacity(channel.isMuted ? 0.35 : channel.isPlaying ? 1 : 0.55)
                    .overlay { if channel.isMuted { MutedMark() } }
                    .frame(width: 34, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Заглушить \(channel.name)", "Mute \(channel.name)"))
            .accessibilityValue(channel.isMuted ? L("заглушен", "muted") : L("слышно", "audible"))
            .help(channel.isMuted ? L("\(channel.name): вернуть звук", "\(channel.name): unmute") : L("\(channel.name): заглушить", "\(channel.name): mute"))

            Text(channel.name.shortAppName).modifier(StripName())
        }
    }
}

private struct StripName: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 10)).foregroundStyle(Theme.inkMuted).lineLimit(1).truncationMode(.tail).minimumScaleFactor(0.88)
            .frame(width: MixerTile.stripWidth - 2).accessibilityHidden(true)
    }
}

private struct OutputStrip: View {
    let mixer: Mixer

    var body: some View {
        VStack(spacing: 5) {
            Percent(value: mixer.outputVolume, isMuted: mixer.isOutputMuted)
            Fader(name: L("Общая громкость", "Master volume"), value: mixer.outputVolume, isMuted: mixer.isOutputMuted, set: mixer.setOutputVolume)
            Button(action: mixer.toggleOutputMute) {
                Image(systemName: mixer.isOutputMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(mixer.isOutputMuted ? Theme.inkMuted : Theme.ink)
                    .frame(width: 34, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(mixer.output == nil)
            .accessibilityLabel(L("Заглушить всё", "Mute everything"))
            .accessibilityValue(mixer.isOutputMuted ? L("заглушено", "muted") : L("слышно", "audible"))

            Text(mixer.output != nil && mixer.outputVolume == nil ? L("вручную", "by hand") : L("всё", "all")).modifier(StripName())
        }
        .help(mixer.outputVolume == nil ? L("Громкость меняется на самом устройстве", "The volume is set on the device itself") : L("Общая громкость", "Master volume"))
    }
}

extension String {
    /// Where there is room for one word, "Google" says less than "Chrome".
    var shortAppName: String {
        for maker in ["Google ", "Microsoft ", "Adobe ", "Yandex ", "Яндекс "] where hasPrefix(maker) { return String(dropFirst(maker.count)) }
        return self
    }
}

/// A slash over the icon of a silenced app.
private struct MutedMark: View {
    var body: some View {
        Capsule().fill(Theme.ink).frame(width: 27, height: 1.8).rotationEffect(.degrees(-45))
    }
}

private struct Percent: View {
    let value: Double?
    let isMuted: Bool

    var body: some View {
        Text(value.map { "\(Int(($0 * 100).rounded()))" } ?? "–")
            .font(Theme.monoSmall)
            .foregroundStyle(isMuted ? Theme.inkFaint : Theme.inkMuted)
            .strikethrough(isMuted)
            .frame(height: 13)
            .accessibilityHidden(true)
    }
}

private struct PermissionCard: View {
    let isDenied: Bool
    let allow: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Нужно разрешение на звук", "Sound needs a permission")).font(Theme.bodyStrong).foregroundStyle(Theme.ink)
            Text(isDenied
                ? L("Включи Ricasso в Настройках: Конфиденциальность, Запись экрана и системного звука.", "Turn Ricasso on in System Settings: Privacy & Security, Screen & System Audio Recording.")
                : L("Чтобы менять громкость программы, её звук проходит через Ricasso. macOS называет это записью. Ничего не сохраняется.", "To change the volume of an app, its sound goes through Ricasso. macOS calls this recording. Nothing is saved."))
                .font(Theme.small)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(action: allow) {
                    Text(isDenied ? L("Открыть Настройки", "Open Settings") : L("Разрешить", "Allow")).font(Theme.bodyStrong).padding(.horizontal, 12).frame(height: 27)
                }
                .buttonStyle(KeyButtonStyle(tone: .accent))
                Button(L("Не сейчас", "Not now"), action: dismiss).buttonStyle(QuietButtonStyle())
            }
        }
        .padding(.horizontal, 6)
        .frame(maxHeight: .infinity, alignment: .leading)
    }
}

/// The current device with a list of the others behind it.
struct DeviceMenu: View {
    let label: String
    let selected: String
    let devices: [SoundDevice]
    let selectedID: String?
    let choose: (String) -> Void

    var body: some View {
        QuietMenu(name: label, value: selected, height: 20, groups: {
            [ChoiceGroup(title: label, choices: devices.map { device in
                Choice(title: device.name, symbol: device.kind.outputSymbol, isOn: device.id == selectedID) { choose(device.id) }
            })]
        }) {
            HStack(spacing: 5) {
                Text(selected).lineLimit(1).truncationMode(.middle).frame(maxWidth: 200)
                MenuArrow()
            }
        }
    }
}

extension SoundDevice.Kind {
    var outputSymbol: String {
        switch self {
        case .builtIn: "laptopcomputer"
        case .headphones: "headphones"
        case .display: "display"
        case .usb: "hifispeaker"
        case .airPlay: "airplay.audio"
        case .virtual, .other: "speaker.wave.2"
        }
    }

    var inputSymbol: String {
        switch self {
        case .builtIn: "laptopcomputer"
        case .headphones: "headphones"
        case .display: "display"
        case .usb: "music.mic"
        case .airPlay, .virtual, .other: "mic"
        }
    }
}
