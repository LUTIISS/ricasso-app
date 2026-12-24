import AppKit
import RicassoCore
import RicassoStandIns
import RicassoUI
import SwiftUI
import UniformTypeIdentifiers

/// The screens on the page in `site`: `swift run RicassoStage site/shots site`.
///
/// The page shows nothing that the app does not. These are the real views on made-up data, so after a change in the
/// interface one command brings the page up to date.
enum Site {
    static var shots: [Shot] { [
        Shot(name: "panel") { Shot.panel(desk()) },
        Shot(name: "panel-lid") {
            let scene = desk()
            scene.sleep.choose(.awakeLidClosed)
            scene.sleep.choose(.untilMorning)
            await scene.sleep.settled()
            return Shot.panel(scene)
        },
        Shot(name: "panel-sound") {
            let scene = desk()
            for (id, volume) in [("com.google.Chrome", 0.2), ("com.spotify.client", 0.35), ("com.valvesoftware.steam", 0.5)] { scene.mixer.setVolume(volume, for: id) }
            scene.mixer.toggleMute("ru.keepcoder.Telegram")
            return Shot.panel(scene)
        },
        Shot(name: "panel-mute") {
            let scene = desk()
            scene.microphone.toggleMute()
            return Shot.panel(scene)
        },
        Shot(name: "panel-frozen") { Shot.panel(frozen()) },
        Shot(name: "panel-woken") {
            let scene = frozen()
            scene.warmUp.wakeAll()
            await scene.warmUp.settled()
            return Shot.panel(scene)
        },
        Shot(name: "history") {
            let scene = desk()
            scene.history.add(ClipContents(PasteboardType.html, Data("<!--(figma)-->".utf8)), source: AppReference(bundleID: "com.figma.Desktop", name: "Figma"))
            return Shot.history(scene) { $0.select(scene.history.clips[4].id) }
        },
        Shot(name: "programs") {
            let scene = desk()
            install(discord, on: scene.disk)
            await scene.programs.load()
            await scene.programs.select(discord)
            await scene.programs.measured()
            return Shot.window(scene, .programs)
        },
        Shot(name: "load") { Shot.window(desk(), .load) },
        Shot(name: "battery") { Shot.window(StandInScene(batteryLog: diary()), .battery) },
        Shot(name: "notice-mute") { AnyView(NoticeView(notice: Notice(symbol: "mic.slash.fill", title: L("Микрофон выключен", "Microphone muted"), detail: L("Никто ничего не слышит.", "Nobody hears a thing."), tone: .alert))) },
        Shot(name: "notice-frozen") {
            AnyView(NoticeView(notice: Notice(symbol: "snowflake", title: L("macOS остановила Figma", "macOS has stopped Figma"), detail: L("Кончилась память. Разбуди кнопкой «Разогрев», не закрывая: всё несохранённое на месте.", "Memory ran out. Wake it with Warm-up and do not close it: unsaved work is still there."))))
        },
    ] }

    /// Five apps with sound, all of them as loud as they like. The page turns them down.
    private static func desk() -> StandInScene {
        let apps = [("com.google.Chrome", "Google Chrome"), ("com.spotify.client", "Spotify"), ("ru.keepcoder.Telegram", "Telegram"), ("us.zoom.xos", "zoom.us"), ("com.valvesoftware.steam", "Steam")]
        let scene = StandInScene(apps: apps.map { SoundingApp(id: $0, name: $1, isPlaying: true) }, settings: ["com.spotify.client": .init(volume: 0.75)])
        return scene
    }

    private static func frozen() -> StandInScene {
        let scene = desk()
        scene.frozen.freeze("com.figma.Desktop")
        scene.warmUp.refresh()
        return scene
    }

    private static let discord = InstalledApp(path: "/Applications/Discord.app", bundleID: "com.hnc.Discord", name: "Discord", version: "0.0.371", lastUsed: .now - 86_400 * 100)

    private static func install(_ app: InstalledApp, on disk: StandInPrograms) {
        let library = "/Users/demo/Library/"
        let traces: [(Trace, Int64)] = [
            (Trace(path: app.path, kind: .app), 412_000_000),
            (Trace(path: library + "Application Support/discord", kind: .data), 1_310_000_000),
            (Trace(path: library + "Application Support/Discord PTB", kind: .data, doubt: .resemblance), 86_000_000),
            (Trace(path: library + "Preferences/com.hnc.Discord.plist", kind: .settings), 12_288),
            (Trace(path: library + "Caches/com.hnc.Discord", kind: .cache), 268_000_000),
            (Trace(path: library + "Caches/com.hnc.Discord.ShipIt", kind: .cache), 190_000_000),
            (Trace(path: library + "Logs/Discord", kind: .logs), 6_400_000),
        ]
        disk.apps = disk.apps.filter { !["Sketch", "Safari"].contains($0.name) } + [app]
        disk.traces[app.path] = traces.map(\.0)
        for (trace, size) in traces { disk.sizes[trace.path] = size }
    }

    /// Two hundred days of a battery that wears the way they do: slowly, and never in a straight line.
    private static func diary() -> BatteryLog {
        BatteryLog(entries: (0..<200).map { day in
            let (day, wander) = (Double(day), 22 * sin(Double(day) / 11) + 13 * sin(Double(day) / 4.3 + 1) + 7 * sin(Double(day) / 1.7))
            return BatteryLog.Entry(date: .now - (200 - day) * 86_400, fullCharge: Int(6010 - day * 1.85 + wander), designCharge: 6249, cycles: Int(day * 0.43))
        })
    }
}

extension NSBitmapImageRep {
    /// AVIF: macOS writes it itself, and it is several times smaller than PNG with the noise of the glass in it.
    func avif(quality: Double) -> Data? {
        let data = NSMutableData()
        guard let image = cgImage, let destination = CGImageDestinationCreateWithData(data, "public.avif" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
