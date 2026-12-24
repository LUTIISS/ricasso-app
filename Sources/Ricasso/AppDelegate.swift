import AppKit
import RicassoCore
import RicassoSystem

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var desk: Desk?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isAlreadyRunning else {
            NSApp.terminate(nil)
            return
        }
        guard !Self.installWaitingUpdate() else {
            NSApp.terminate(nil)
            return
        }
        let desk = Desk()
        self.desk = desk
        NSApp.mainMenu = Self.makeMenu(desk)
        desk.onLanguage = { [weak desk] in if let desk { NSApp.mainMenu = Self.makeMenu(desk) } }
    }

    /// Opening the app again from Finder or Spotlight shows it. A click in the Dock brings the open window back, from the
    /// Dock too.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        desk?.show()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let desk else { return .terminateNow }
        Task {
            await desk.shutDown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Fetched by the last run. This is the best moment to put it in place: nothing is held yet, no sleep, no microphone, no
    /// sound, so a restart takes nothing away.
    private static func installWaitingUpdate() -> Bool {
        guard Preferences().values.updatesItself, let update = SelfUpdate(), update.canReplaceItself, update.waiting != nil else { return false }
        do { try update.install() } catch {
            Journal.trouble("update: \(error.localizedDescription)")
            return false
        }
        Successor.call()
        return true
    }

    private var isAlreadyRunning: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        // An app that has just quit may still be on the list. Whoever steps back for it leaves nobody running.
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { $0 != .current && !$0.isTerminated && kill($0.processIdentifier, 0) == 0 }
    }

    /// Seen only while the window is open. But without it Command-C, Command-V and Command-A do nothing in the search field.
    private static func makeMenu(_ desk: Desk) -> NSMenu {
        let edit = NSMenu(title: L("Правка", "Edit"))
        edit.addItem(withTitle: L("Отменить", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Вырезать", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Скопировать", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Вставить", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Выбрать всё", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: L("Окно", "Window"))
        window.addItem(withTitle: L("Свернуть", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: L("Закрыть", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let app = NSMenu(title: "Ricasso")
        app.addItem(MenuAction.item(L("Настройки…", "Settings…"), key: ",") { [weak desk] in desk?.openWindow(.settings) })
        app.addItem(.separator())
        app.addItem(withTitle: L("Скрыть Ricasso", "Hide Ricasso"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: L("Выйти из Ricasso", "Quit Ricasso"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let menu = NSMenu()
        for submenu in [app, edit, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            menu.addItem(item)
        }
        return menu
    }
}
