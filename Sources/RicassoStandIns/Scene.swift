import AppKit
import RicassoCore
import RicassoUI

/// A believable desk for pictures and interface tests: a few apps playing, a few microphones, a few things copied.
public final class StandInScene {
    public let power = StandInPower()
    /// A little in the past, so that everything copied below was copied before now.
    public let clock = StandInClock(now: .now - 3600)
    public let sound = StandInSound()
    public let microphones = StandInMicrophones()
    public let clips = StandInClips()
    public let vitals = StandInVitals()
    public let disk = StandInPrograms()

    public let monitor: Monitor
    public let gauges: Gauges
    public let warmUp: WarmUp
    public let consumers: Consumers
    public let programs: Programs
    public let sleep: SleepKeeper
    public let mixer: Mixer
    public let microphone: MicrophoneKeeper
    public let history: ClipHistory
    public var model: AppModel

    public static let battery = BatteryReport(
        level: 80, isCharging: false, isPluggedIn: true, charge: 4421, fullCharge: 5635, designCharge: 6249, cycles: 87, celsius: 30.6, volts: 12.4,
        amperes: 0, adapter: .init(watts: 100, volts: 20, name: "pd charger"), systemWatts: 21.4
    )

    /// Apps that can be frozen and woken up.
    public final class Freezer {
        /// Open and awake, but one signal away from being frozen.
        private let open = [
            AppReference(bundleID: "com.google.Chrome", name: "Google Chrome"), AppReference(bundleID: "com.figma.Desktop", name: "Figma"),
            AppReference(bundleID: "ru.keepcoder.Telegram", name: "Telegram"),
        ]
        public private(set) var frozen: [AppReference] = []

        public func freeze(_ bundleID: String) { frozen += open.filter { $0.bundleID == bundleID } }

        public private(set) var woken: [AppReference] = []

        public init() {}

        public func wake(_ apps: [AppReference]) {
            woken += apps
            frozen.removeAll(where: apps.contains)
        }
    }

    public let frozen = Freezer()

    public static let studioMicrophone = Microphone(id: "studio", name: "Razer Seiren V2 Pro", kind: .usb)
    public static let builtInMicrophone = Microphone(id: "built-in", name: "MacBook Pro", kind: .builtIn)
    public static let airPods = Microphone(id: "airpods", name: "AirPods Max", kind: .headphones)

    public init(
        apps: [SoundingApp] = [
            SoundingApp(id: "com.google.Chrome", name: "Google Chrome", isPlaying: true),
            SoundingApp(id: "com.spotify.client", name: "Spotify", isPlaying: true),
            SoundingApp(id: "ru.keepcoder.Telegram", name: "Telegram", isPlaying: false),
            SoundingApp(id: "us.zoom.xos", name: "zoom.us", isPlaying: true),
        ],
        settings: [String: Mixer.Setting] = [
            "com.spotify.client": .init(volume: 0.35), "ru.keepcoder.Telegram": .init(volume: 0.7, isMuted: true),
        ],
        filled: Bool = true, batteryLog: BatteryLog = BatteryLog()
    ) {
        sleep = SleepKeeper(power: power, scheduler: clock)

        sound.apps = apps
        sound.outputs = [
            SoundDevice(id: "studio-display", name: "Studio Display", kind: .display),
            SoundDevice(id: "speakers", name: "MacBook Pro", kind: .builtIn),
            SoundDevice(id: "airpods-out", name: "AirPods Max", kind: .headphones),
        ]
        sound.currentOutputID = "studio-display"
        mixer = Mixer(system: sound, settings: settings)

        microphones.microphones = [Self.studioMicrophone, Self.builtInMicrophone]
        microphones.currentID = Self.studioMicrophone.id
        microphones.listeners = [Listener(name: "Google Chrome", microphoneIDs: [Self.studioMicrophone.id])]
        var memory = MicrophoneKeeper.Memory()
        memory.main = .init(id: Self.studioMicrophone.id, name: Self.studioMicrophone.name)
        let clock = clock
        microphone = MicrophoneKeeper(system: microphones, memory: memory, now: { clock.now })

        history = ClipHistory(store: clips, now: { clock.now })
        monitor = Monitor(source: vitals)
        monitor.isWatched = true
        if filled { for _ in 0..<Monitor.capacity { monitor.look() } }
        gauges = Gauges(
            battery: { Self.battery }, verdict: { $0(.init(capacity: 0.95)) }, disk: { $0(Volume(name: "Macintosh HD", total: 494_384_795_648, free: 81_400_000_000)) },
            // The clock of the scene starts an hour ago. Soon after midnight that is yesterday, and the diary has a line a day.
            log: batteryLog, now: { max(clock.now, .now) }
        )
        let frozen = frozen
        warmUp = WarmUp(find: { frozen.frozen }, wake: { frozen.wake($0) })
        var look = 0.0
        consumers = Consumers(cores: 12, now: { clock.now }) {
            // Every look finds three seconds more on the clock, and a part of them spent by everybody.
            look += 1
            clock.advance(by: 3)
            return Self.processes.map { row in
                var row = row
                row.processorTime *= 1 + look * 0.008
                return row
            }
        }
        programs = Programs(system: disk)
        let preferences = Preferences(defaults: StandInDefaults.make())
        model = AppModel(
            sleep: sleep, mixer: mixer, microphone: microphone, history: history, thumbnails: ClipThumbnails(history: history), monitor: monitor, gauges: gauges, warmUp: warmUp,
            consumers: consumers, programs: programs, apps: Self.apps, preferences: preferences
        )
        let (sleep, mixer) = (sleep, mixer)
        model.actions.giveConsent = { Task { await sleep.giveConsent() } }
        model.actions.allowCapture = { Task { await mixer.allowCapture() } }
        if filled { fill() }
    }

    public static let apps = RunningApps(find: {
        [
            AppReference(bundleID: "com.google.Chrome", name: "Google Chrome"), AppReference(bundleID: "com.figma.Desktop", name: "Figma"),
            AppReference(bundleID: "com.spotify.client", name: "Spotify"), AppReference(bundleID: "ru.keepcoder.Telegram", name: "Telegram"),
            AppReference(bundleID: "com.apple.dt.Xcode", name: "Xcode"), AppReference(bundleID: "us.zoom.xos", name: "zoom.us"),
        ]
    })

    /// The same scene with something unusual in it.
    public func model(invitation: LoginInvitation = LoginInvitation(), updates: Updates? = nil) -> AppModel {
        AppModel(
            sleep: sleep, mixer: mixer, microphone: microphone, history: history, thumbnails: model.thumbnails, monitor: monitor, gauges: gauges, warmUp: warmUp,
            consumers: consumers, programs: programs, apps: Self.apps, invitation: invitation, updates: updates, preferences: model.preferences, actions: model.actions
        )
    }

    private func fill() {
        let figma = AppReference(bundleID: "com.figma.Desktop", name: "Figma")
        let chrome = AppReference(bundleID: "com.google.Chrome", name: "Google Chrome")
        let terminal = AppReference(bundleID: "com.apple.Terminal", name: L("Терминал", "Terminal"))
        let telegram = AppReference(bundleID: "ru.keepcoder.Telegram", name: "Telegram")

        func add(_ contents: ClipContents, _ source: AppReference) {
            history.add(contents, source: source)
            clock.advance(by: 340)
        }
        add(ClipContents(text: L("Встречу перенесли на четверг, 14:00. Ссылка та же.", "The meeting moved to Thursday, 14:00. Same link.")), telegram)
        add(ClipContents(files: [URL(filePath: L("/Users/demo/Desktop/Smeta-dekabr.pdf", "/Users/demo/Desktop/Estimate-December.pdf"))]), AppReference(bundleID: "com.apple.finder", name: "Finder"))
        add(ClipContents(text: "https://developer.apple.com/design/human-interface-guidelines/the-menu-bar"), chrome)
        add(ClipContents(PasteboardType.png, Self.picture()), figma)
        add(ClipContents(text: "#3B5B92"), figma)
        add(ClipContents(text: "swift test --filter SleepKeeper"), terminal)
        add(ClipContents(text: L("Мак не уснёт, пока идёт сборка, даже если закрыть крышку и уйти.", "The Mac stays awake while the build runs, even if you close the lid and leave.")), telegram)
    }

    /// Hills at night, drawn here so that no real picture ends up in the tests.
    static func picture() -> Data {
        let size = NSSize(width: 480, height: 300)
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 480, pixelsHigh: 300, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGradient(starting: NSColor(red: 0.78, green: 0.70, blue: 0.74, alpha: 1), ending: NSColor(red: 0.22, green: 0.31, blue: 0.50, alpha: 1))!
            .draw(in: NSRect(origin: .zero, size: size), angle: 90)
        for (base, color) in [(120.0, NSColor(red: 0.27, green: 0.36, blue: 0.55, alpha: 1)), (70.0, NSColor(red: 0.13, green: 0.19, blue: 0.33, alpha: 1))] {
            let hill = NSBezierPath()
            hill.move(to: .zero)
            for x in stride(from: 0.0, through: 480, by: 8) { hill.line(to: NSPoint(x: x, y: base + sin(x / 70 + base) * 34)) }
            hill.line(to: NSPoint(x: 480, y: 0))
            color.setFill()
            hill.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])!
    }
}
