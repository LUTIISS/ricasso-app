import Foundation
import Observation
import RicassoCore

/// The pages of the window.
public enum Page: String, CaseIterable, Identifiable, Sendable {
    case overview, load, battery, programs, settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: L("обзор", "overview")
        case .load: L("нагрузка", "load")
        case .battery: L("батарея", "battery")
        case .programs: L("программы", "apps")
        case .settings: L("настройки", "settings")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .load: "chart.bar.xaxis"
        case .battery: "battery.75percent"
        case .programs: "trash"
        case .settings: "gearshape"
        }
    }
}

/// Which page of the window is open. Lives outside of the window, so that it opens where it was left.
@Observable
public final class Navigation {
    public var page = Page.overview

    public init() {}
}

/// What the interface asks the app to do.
public struct AppActions {
    public var copy: (Clip) -> Void = { _ in }
    public var dragProvider: (Clip) -> NSItemProvider = { _ in NSItemProvider() }
    public var openHistory: () -> Void = {}
    public var copyScreenText: () -> Void = {}
    public var pickColor: () -> Void = {}
    public var stripFormatting: () -> Void = {}
    public var fixLayout: () -> Void = {}
    public var openClipboardAccess: () -> Void = {}
    public var openSoundAccess: () -> Void = {}
    public var openDiskAccess: () -> Void = {}
    public var openTrash: () -> Void = {}
    public var showInFinder: (String) -> Void = { _ in }
    /// These two show a system dialog, which takes the keyboard and with it the panel.
    public var giveConsent: () -> Void = {}
    public var allowCapture: () -> Void = {}
    /// `nil` opens the window where it was left.
    public var openPage: (Page?) -> Void = { _ in }
    public var quit: () -> Void = {}

    public init() {}
}

/// Everything the interface shows. One object, so that the app, the tests and the pictures build it the same way.
public struct AppModel {
    public let sleep: SleepKeeper
    public let mixer: Mixer
    public let microphone: MicrophoneKeeper
    public let history: ClipHistory
    public let thumbnails: ClipThumbnails
    public let monitor: Monitor
    public let gauges: Gauges
    public let warmUp: WarmUp
    public let consumers: Consumers
    public let programs: Programs
    public let apps: RunningApps
    public let invitation: LoginInvitation
    /// `nil` where there is nothing to bring up to date: in the tests, and in the pictures.
    public let updates: Updates?
    public let preferences: Preferences
    public var actions: AppActions

    public init(
        sleep: SleepKeeper, mixer: Mixer, microphone: MicrophoneKeeper, history: ClipHistory, thumbnails: ClipThumbnails, monitor: Monitor,
        gauges: Gauges, warmUp: WarmUp, consumers: Consumers, programs: Programs, apps: RunningApps = RunningApps(), invitation: LoginInvitation = LoginInvitation(),
        updates: Updates? = nil, preferences: Preferences, actions: AppActions = AppActions()
    ) {
        self.sleep = sleep
        self.mixer = mixer
        self.microphone = microphone
        self.history = history
        self.thumbnails = thumbnails
        self.monitor = monitor
        self.gauges = gauges
        self.warmUp = warmUp
        self.consumers = consumers
        self.programs = programs
        self.apps = apps
        self.invitation = invitation
        self.updates = updates
        self.preferences = preferences
        self.actions = actions
    }
}
