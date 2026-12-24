import AppKit

/// A menu item with a closure instead of a target.
final class MenuAction: NSObject {
    private let perform: () -> Void

    private init(_ perform: @escaping () -> Void) { self.perform = perform }

    @objc private func run() { perform() }

    static func item(_ title: String, key: String = "", _ perform: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(perform)
        let item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: key)
        item.target = action
        // The item holds its target weakly, and somebody has to keep it alive.
        item.representedObject = action
        return item
    }
}
