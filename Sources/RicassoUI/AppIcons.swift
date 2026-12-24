import AppKit
import SwiftUI

/// Finds the icon of an app by its bundle identifier. Icons are asked for on every redraw, so they are remembered.
public final class AppIcons {
    public static let shared = AppIcons()

    private var known: [String: NSImage] = [:]

    public func icon(for id: String) -> NSImage? {
        if let icon = known[id] { return icon }
        let path = id.hasPrefix("/") ? id : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
        guard let path else { return nil }
        // Safari lies in /Applications as a link, and a link has an arrow on its icon.
        let icon = NSWorkspace.shared.icon(forFile: URL(filePath: path).resolvingSymlinksInPath().path)
        known[id] = icon
        return icon
    }
}

struct AppIcon: View {
    let id: String
    var size: CGFloat = 22

    var body: some View {
        Group {
            if let icon = AppIcons.shared.icon(for: id) {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "app.dashed").resizable().foregroundStyle(Theme.inkMuted)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
