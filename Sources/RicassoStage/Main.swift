import AppKit
import RicassoCore
import RicassoStandIns
import RicassoUI
import SwiftUI

/// Draws the screens on made-up data into PNG files: `swift run RicassoStage <folder> [name filter] [ru or en]`.
@main
enum Stage {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let folder = URL(filePath: arguments.count > 1 ? arguments[1] : "shots", directoryHint: .isDirectory)
        let filter = arguments.count > 2 ? arguments[2] : nil
        if arguments.count > 3, let language = Language(rawValue: arguments[3]) { Language.current = language }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApplication.shared.setActivationPolicy(.prohibited)

        if filter == "icon" {
            for (name, isSmall) in [("icon", false), ("icon-small", true)] {
                guard let image = ImageRenderer(content: IconArt(isSmall: isSmall)).cgImage else { continue }
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
            }
            return
        }

        if filter == "site" {
            for language in Language.allCases {
                Language.current = language
                let folder = folder.appending(path: language.rawValue, directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for shot in Site.shots { try await shot.render(isBare: true, scale: 3, patience: 40).avif(quality: 0.6)?.write(to: folder.appending(path: "\(shot.name).avif")) }
            }
            return
        }

        for shot in Shot.all where filter.map(shot.name.contains) ?? true {
            try await shot.render().representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(shot.name).png"))
        }
    }
}

struct Shot {
    let name: String
    /// Pressed one after another before the picture is taken, by the names VoiceOver reads.
    var presses: [String] = []
    let makeView: @MainActor () async -> AnyView

    static var all: [Shot] { [
        Shot(name: "panel-usual") { panel(StandInScene()) },
        Shot(name: "panel-awake") {
            let scene = StandInScene()
            scene.sleep.choose(.awake)
            scene.sleep.choose(.twoHours)
            await scene.sleep.settled()
            return panel(scene)
        },
        Shot(name: "list-sleep", presses: [L("Подробнее: С крышкой", "More: Lid closed")]) {
            let scene = StandInScene()
            scene.sleep.choose(.awakeLidClosed)
            await scene.sleep.settled()
            return panel(scene)
        },
        Shot(name: "list-microphone", presses: [L("Подробнее: Микрофон", "More: Microphone")]) { panel(StandInScene()) },
        Shot(name: "list-warm-up", presses: [L("Подробнее: Разогрев", "More: Warm-up")]) { panel(StandInScene()) },
        Shot(name: "list-output", presses: [L("Куда идёт звук", "Where the sound goes")]) { panel(StandInScene()) },
        Shot(name: "list-menu", presses: [L("Настройки и выход", "Settings and quit")]) { panel(StandInScene()) },
        Shot(name: "panel-closed-muted") {
            let scene = StandInScene()
            scene.sleep.batteryChanged(Battery(level: 62, isDischarging: true))
            scene.sleep.choose(.awakeLidClosed)
            await scene.sleep.settled()
            scene.microphone.toggleMute()
            return panel(scene)
        },
        Shot(name: "state-permissions") {
            let scene = StandInScene()
            scene.power.canDisableSleep = false
            scene.sleep.choose(.awakeLidClosed)
            scene.sound.capturePermission = .notAsked
            scene.mixer.refresh()
            scene.mixer.setVolume(0.4, for: "com.google.Chrome")
            scene.history.intake = .blocked
            return panel(scene)
        },
        Shot(name: "state-update") {
            let system = StandInUpdates(waiting: "0.3.1")
            return AnyView(PanelView(model: StandInScene().model(updates: Updates(system: system))))
        },
        Shot(name: "state-empty") {
            let scene = StandInScene(apps: [], settings: [:], filled: false)
            scene.microphones.microphones = []
            scene.microphones.currentID = nil
            scene.microphones.listeners = []
            scene.microphones.onChange()
            return panel(scene)
        },
        Shot(name: "state-warnings") {
            let scene = StandInScene(apps: (1...9).map { SoundingApp(id: ["com.google.Chrome", "com.spotify.client", "us.zoom.xos"][$0 % 3] + "\($0)", name: L("Программа \($0)", "App \($0)"), isPlaying: true) }, settings: [:])
            scene.power.isSleepDisabled = true
            scene.sleep.refresh()
            scene.sound.outputVolume = nil
            scene.sound.error = StandInError(L("устройство отключено", "the device is disconnected"))
            scene.mixer.chooseOutput("speakers")
            scene.microphones.stubborn = [StandInScene.studioMicrophone.id]
            scene.microphone.toggleMute()
            return panel(scene)
        },
        Shot(name: "history-text") {
            let scene = StandInScene()
            scene.history.togglePin(scene.history.clips[5].id)
            return history(scene) { $0.select(scene.history.clips[0].id) }
        },
        Shot(name: "history-image") {
            let scene = StandInScene()
            return history(scene) { $0.select(scene.history.clips[3].id) }
        },
        Shot(name: "history-object") {
            let scene = StandInScene()
            scene.history.add(ClipContents(PasteboardType.html, Data("<!--(figma)-->".utf8)), source: AppReference(bundleID: "com.figma.Desktop", name: "Figma"))
            return history(scene)
        },
        Shot(name: "panel-invitation") {
            let scene = StandInScene()
            return AnyView(PanelView(model: scene.model(invitation: LoginInvitation(isOpen: true))))
        },
        Shot(name: "history-color") {
            let scene = StandInScene()
            return history(scene) { $0.select(scene.history.clips[2].id) }
        },
        Shot(name: "history-nothing") { history(StandInScene()) { $0.query = "йцукен" } },
        Shot(name: "window-overview") { window(StandInScene(), .overview) },
        Shot(name: "window-load") {
            let scene = StandInScene()
            scene.frozen.freeze("com.figma.Desktop")
            scene.warmUp.refresh()
            return window(scene, .load)
        },
        Shot(name: "window-battery") {
            let entries = (0..<200).map { day in
                let worn = Int(Double(day) * 1.9) + (day % 7) * 9
                return BatteryLog.Entry(date: .now - Double(200 - day) * 86_400, fullCharge: 6010 - worn, designCharge: 6249, cycles: day / 3)
            }
            return window(StandInScene(batteryLog: BatteryLog(entries: entries)), .battery)
        },
        Shot(name: "window-battery-first-day") { window(StandInScene(), .battery) },
        Shot(name: "window-programs") {
            let scene = StandInScene()
            await scene.programs.load()
            await scene.programs.select(scene.disk.apps[6])
            await scene.programs.measured()
            return window(scene, .programs)
        },
        Shot(name: "window-programs-start") {
            let scene = StandInScene()
            scene.disk.seesEverything = false
            await scene.programs.load()
            await scene.programs.measured()
            return window(scene, .programs)
        },
        Shot(name: "window-programs-done") {
            let scene = StandInScene()
            await scene.programs.load()
            await scene.programs.measured()
            await scene.programs.select(scene.disk.apps[6])
            await scene.programs.measured()
            await scene.programs.removeChosen()
            return window(scene, .programs)
        },
        Shot(name: "window-programs-leftovers") {
            let scene = StandInScene()
            await scene.programs.load()
            await scene.programs.open(.leftovers)
            await scene.programs.measured()
            return window(scene, .programs)
        },
        Shot(name: "window-programs-caches") {
            let scene = StandInScene()
            await scene.programs.load()
            await scene.programs.open(.caches)
            await scene.programs.measured()
            scene.programs.toggle([scene.disk.spots[0].path])
            return window(scene, .programs)
        },
        Shot(name: "window-settings") { window(StandInScene(), .settings) },
        // Taller than the window ever opens, so that nothing hides below its edge.
        Shot(name: "settings-whole") { window(StandInScene(), .settings, height: 860) },
        Shot(name: "settings-update-ready") { window(StandInScene(), .settings, Updates(system: StandInUpdates(waiting: "0.3.1")), height: 860) },
        Shot(name: "settings-update-waits") {
            let updates = Updates(system: StandInUpdates(waiting: "0.3.1"))
            updates.hold = { .microphone }
            return window(StandInScene(), .settings, updates, height: 860)
        },
        Shot(name: "notices") {
            AnyView(VStack(spacing: 12) {
                NoticeView(notice: Notice(symbol: "mic.slash.fill", title: L("Микрофон выключен", "Microphone muted"), detail: L("Никто ничего не слышит.", "Nobody hears a thing."), tone: .alert))
                NoticeView(notice: Notice(symbol: "mic.fill", title: L("Микрофон включён", "Microphone on"), detail: L("Слушает Google Chrome.", "Google Chrome is listening.")))
                NoticeView(notice: Notice(symbol: "eyedropper", title: "#3B5B92", detail: L("В буфере", "On the clipboard")))
                NoticeView(notice: Notice(symbol: "moon.fill", title: L("Спит как обычно", "Sleeps as usual"), detail: L("Осталось 15 % заряда, сон вернулся.", "15% of charge left, sleep is back.")))
            })
        },
    ] }

    static func history(_ scene: StandInScene, _ prepare: (HistoryBrowser) -> Void = { _ in }) -> AnyView {
        let browser = HistoryBrowser(history: scene.history)
        prepare(browser)
        return AnyView(HistoryView(browser: browser, thumbnails: scene.model.thumbnails, contents: { scene.history.contents(of: $0.id) }, perform: { _ in }))
    }

    static func window(
        _ scene: StandInScene, _ page: Page, _ updates: Updates = Updates(system: StandInUpdates(), lastLook: .now - 3 * 3600), height: CGFloat = MainView.size.height
    ) -> AnyView {
        var actions = SettingsActions()
        actions.permissions = {
            [
                PermissionState(id: "keys", title: L("Универсальный доступ", "Accessibility"), reason: L("Вставка из истории, исправление раскладки", "Pasting from the history, fixing the layout"), isGiven: true, open: {}),
                PermissionState(id: "sound", title: L("Запись системного звука", "System audio recording"), reason: L("Громкость отдельных программ", "The volume of single apps"), isGiven: false, open: {}),
                PermissionState(id: "screen", title: L("Запись экрана", "Screen recording"), reason: L("Текст с экрана", "Text from the screen"), isGiven: false, open: {}),
            ]
        }
        actions.version = "0.3.0"
        actions.updates = updates
        let navigation = Navigation()
        navigation.page = page
        return AnyView(
            MainView(model: scene.model, settings: actions, navigation: navigation).frame(width: MainView.size.width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
    }

    static func panel(_ scene: StandInScene) -> AnyView {
        AnyView(PanelView(model: scene.model))
    }

    /// A window far outside of every screen: SwiftUI draws it for real, and nobody sees it. A bare picture has nothing behind
    /// the corners of the view.
    func render(isBare: Bool = false, scale: CGFloat = 2, patience: Int = 12) async throws -> NSBitmapImageRep {
        // A quiet wallpaper: the glass in a picture has nothing real behind it.
        let wallpaper = LinearGradient(colors: [Color(red: 0.36, green: 0.43, blue: 0.56), Color(red: 0.17, green: 0.2, blue: 0.3)], startPoint: .topTrailing, endPoint: .bottomLeading)
        let view = await makeView()
        let hosting = NSHostingView(rootView: AnyView((isBare ? view : AnyView(view.padding(28).background(wallpaper))).environment(\.accessibilityEnabled, true)))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: hosting.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        if isBare {
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        window.contentView = hosting
        window.orderFrontRegardless()
        for name in presses {
            try await Task.sleep(for: .milliseconds(250))
            hosting.layoutSubtreeIfNeeded()
            press(name, in: hosting)
        }
        // Thumbnails are made in the background.
        for _ in 0..<patience {
            try await Task.sleep(for: .milliseconds(60))
            hosting.layoutSubtreeIfNeeded()
        }
        let size = hosting.bounds.size
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        bitmap.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        window.orderOut(nil)
        return bitmap
    }

    private func press(_ name: String, in view: NSView) {
        func visit(_ object: Any) -> Bool {
            guard let node = object as? NSObject else { return false }
            if node.value(forKey: "accessibilityLabel") as? String == name {
                node.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
                return true
            }
            return (node.value(forKey: "accessibilityChildren") as? [Any] ?? []).contains(where: visit)
        }
        if !(view.accessibilityChildren() ?? []).contains(where: visit) { print("nothing is called \(name)") }
    }
}
