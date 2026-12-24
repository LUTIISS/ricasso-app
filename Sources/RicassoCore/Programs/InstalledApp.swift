import Foundation

/// An app on the disk, with everything that helps to recognize its files elsewhere.
public nonisolated struct InstalledApp: Identifiable, Equatable, Sendable {
    public var path: String
    public var bundleID: String
    /// As Finder shows it.
    public var name: String
    /// The other names it goes by: in its own settings, of its executable.
    public var otherNames: [String]
    /// Extensions, helpers and services inside the bundle. They keep files under their own identifiers.
    public var partIDs: [String]
    /// Folders the app shares with its relatives, as declared in its signature.
    public var groups: [String]
    public var version: String?
    /// `nil` when macOS does not know, for example because only the other account uses it.
    public var lastUsed: Date?
    /// Why it cannot be removed, for example because it is a part of macOS.
    public var refusal: String?
    /// The folder for apps is one for all accounts of the Mac, and so is everything in it.
    public var isForEverybody: Bool
    /// The same app somewhere else on the disk. It uses the same files.
    public var copies: [String]

    public init(
        path: String, bundleID: String, name: String, otherNames: [String] = [], partIDs: [String] = [], groups: [String] = [], version: String? = nil,
        lastUsed: Date? = nil, refusal: String? = nil, isForEverybody: Bool = false, copies: [String] = []
    ) {
        self.path = path
        self.bundleID = bundleID
        self.name = name
        self.otherNames = otherNames
        self.partIDs = partIDs
        self.groups = groups
        self.version = version
        self.lastUsed = lastUsed
        self.refusal = refusal
        self.isForEverybody = isForEverybody
        self.copies = copies
    }

    public var id: String { path }
}

/// Something an app has left on the disk.
public nonisolated struct Trace: Identifiable, Equatable, Sendable {
    public enum Kind: Int, CaseIterable, Sendable {
        case app, data, container, settings, cache, logs, launch
    }

    /// Why it is shown and not chosen: this is for the person to decide.
    public enum Doubt: Equatable, Sendable {
        /// Only begins like the name of the app: `Docker Desktop` for Docker.
        case resemblance
        /// Somebody else on this Mac uses it too.
        case shared(String)
        /// What is inside cannot be made again: databases, virtual machines, saved games.
        case precious
    }

    public var path: String
    public var kind: Kind
    public var doubt: Doubt?

    public init(path: String, kind: Kind, doubt: Doubt? = nil) {
        (self.path, self.kind, self.doubt) = (path, kind, doubt)
    }

    public var id: String { path }
}

/// A folder where apps leave files.
public nonisolated struct TracePlace: Equatable, Sendable {
    /// Inside of a Library folder.
    public let folder: String
    public let kind: Trace.Kind
    /// Some folders are named after the identifier only, others after the name as well.
    public let knowsNames: Bool

    public init(_ folder: String, _ kind: Trace.Kind, knowsNames: Bool = false) {
        (self.folder, self.kind, self.knowsNames) = (folder, kind, knowsNames)
    }

    public static let all: [TracePlace] = [
        .init("Application Support", .data, knowsNames: true),
        .init("Application Support/CrashReporter", .logs, knowsNames: true),
        .init("Containers", .container),
        .init("Group Containers", .container),
        .init("Application Scripts", .container),
        .init("Preferences", .settings),
        .init("Preferences/ByHost", .settings),
        .init("SyncedPreferences", .settings),
        .init("Saved Application State", .settings),
        .init("Autosave Information", .settings),
        .init("Cookies", .settings),
        .init("Caches", .cache, knowsNames: true),
        .init("HTTPStorages", .cache),
        .init("WebKit", .cache),
        .init("Logs", .logs, knowsNames: true),
        .init("Logs/DiagnosticReports", .logs, knowsNames: true),
        .init("LaunchAgents", .launch, knowsNames: true),
        .init("LaunchDaemons", .launch, knowsNames: true),
        .init("PrivilegedHelperTools", .launch),
    ]
}
