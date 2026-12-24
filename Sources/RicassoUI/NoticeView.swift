import SwiftUI

/// A short message at the bottom of the screen. It answers a shortcut pressed while the panel is closed.
public struct Notice: Equatable, Sendable {
    public enum Tone: Sendable {
        case plain, on, alert
    }

    public var symbol: String
    public var title: String
    public var detail: String?
    public var tone: Tone

    public init(symbol: String, title: String, detail: String? = nil, tone: Tone = .plain) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.tone = tone
    }
}

public struct NoticeView: View {
    let notice: Notice

    public init(notice: Notice) {
        self.notice = notice
    }

    public var body: some View {
        HStack(spacing: 12) {
            Image(systemName: notice.symbol).font(.system(size: 18, weight: .medium)).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if let detail = notice.detail {
                    Text(detail).font(Theme.small).opacity(0.8).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(minHeight: 52)
        .frame(maxWidth: 380)
        .fixedSize(horizontal: true, vertical: true)
        .background { if notice.tone == .plain { Glass(radius: 14) } else { shape.fill(plate) } }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    private var plate: Color {
        switch notice.tone {
        case .plain: Theme.ground
        case .on: Theme.accent
        case .alert: Theme.alert
        }
    }

    private var ink: Color {
        switch notice.tone {
        case .plain: Theme.ink
        case .on: Theme.onAccent
        case .alert: Theme.onAlert
        }
    }
}
