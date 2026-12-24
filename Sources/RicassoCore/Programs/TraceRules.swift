import Foundation

/// Decides whose a file is by its name alone.
///
/// Strict on purpose. A missed cache costs some space, a wrong folder costs somebody's work. An identifier has to match
/// from the beginning and up to a dot, a name has to match as a whole. Everything less certain comes with a doubt: it is
/// shown, and never chosen by itself.
public nonisolated struct TraceRules: Sendable {
    public let app: InstalledApp
    private let own: Marks
    private let others: [Marks]
    /// The same app elsewhere on the disk goes on using the same files.
    private let copy: String?

    /// Everything an app can be recognized by.
    private struct Marks {
        let title: String
        let claims: [String]
        let names: Set<String>
        /// Without the vendor in front: "Chrome" for Google Chrome. Good only inside of the vendor's folder.
        let shortNames: Set<String>
        let groups: Set<String>
    }

    public init(app: InstalledApp, among installed: [InstalledApp]) {
        self.app = app
        own = Self.marks(of: app)
        others = installed.filter { $0.path != app.path }.map(Self.marks)
        copy = app.copies.first ?? installed.first { $0.path != app.path && $0.bundleID == app.bundleID }?.path
    }

    /// `nil` when the entry has nothing to do with the app.
    public struct Match: Equatable, Sendable {
        public var doubt: Trace.Doubt?

        public init(doubt: Trace.Doubt? = nil) { self.doubt = doubt }

        public static let certain = Match()
    }

    /// Whether an entry of one of the known folders belongs to the app.
    public func match(_ entry: String, in place: TracePlace) -> Match? {
        guard !Self.isOfMacOS(entry) else { return nil }
        let name = Self.folded(entry)
        guard let match = matchByGroup(name, in: place) ?? matchByIdentifier(Self.withoutTeam(name)) ?? matchByName(name, in: place) else { return nil }
        return weighed(match, name: name, vendor: nil, in: place)
    }

    /// `Google` in Application Support belongs to a vendor, and only `Google/Chrome` in it to Chrome. Such a folder is
    /// looked into, but never taken as a whole.
    public func isVendor(_ entry: String) -> Bool {
        let entry = Self.folded(entry)
        return Self.vendors(of: app).contains(entry) && !own.names.contains(entry)
    }

    public func match(_ entry: String, insideVendor vendor: String, in place: TracePlace) -> Match? {
        guard !Self.isOfMacOS(entry) else { return nil }
        let name = Self.folded(entry)
        // JetBrains keeps a folder for every version: `WebStorm2025.3`.
        let bare = String(name.reversed().drop { $0.isNumber || $0 == "." || $0 == " " }.reversed())
        guard let match = matchByIdentifier(name) ?? matchByShortName(bare) ?? matchByShortName(name) ?? matchByFullName(bare) ?? matchByFullName(name) ?? resemblance(name) else { return nil }
        return weighed(match, name: bare, vendor: Self.folded(vendor), in: place)
    }

    /// The last word: another copy of the app, or something that cannot be made again.
    private func weighed(_ match: Match, name: String, vendor: String?, in place: TracePlace) -> Match {
        if match.doubt == nil, let copy { return Match(doubt: .shared(copy)) }
        if match.doubt == nil, Precious.isKnown(name, vendor: vendor, kind: place.kind) { return Match(doubt: .precious) }
        return match
    }

    // MARK: Groups and identifiers

    private func matchByGroup(_ entry: String, in place: TracePlace) -> Match? {
        guard place.folder == "Group Containers" || place.folder == "Application Scripts", own.groups.contains(entry) else { return nil }
        return others.first { $0.groups.contains(entry) }.map { Match(doubt: .shared($0.title)) } ?? .certain
    }

    /// The longest claim wins: `com.google.Chrome.canary.plist` is not Chrome's while Canary is installed.
    private func matchByIdentifier(_ entry: String) -> Match? {
        guard let length = Self.longest(of: own.claims, for: entry) else { return nil }
        let rivals = others.compactMap { other in Self.longest(of: other.claims, for: entry).map { (other.title, $0) } }
        if rivals.contains(where: { $0.1 > length }) { return nil }
        return rivals.first { $0.1 == length }.map { Match(doubt: .shared($0.0)) } ?? .certain
    }

    private static func longest(of claims: [String], for entry: String) -> Int? {
        let bare = Leftovers.withoutKnownEndings(entry)
        return claims.filter { claim in
            // `notion.id` is a whole identifier, but as a beginning two words are too little to tell anything.
            entry == claim || bare == claim || claim.count(where: { $0 == "." }) > 1 && entry.hasPrefix(claim + ".")
        }.map(\.count).max()
    }

    /// Shared folders carry the vendor's team in front: `6N38VWS5BX.ru.keepcoder.Telegram`, `group.com.figma`.
    static func withoutTeam(_ entry: String) -> String {
        guard let dot = entry.firstIndex(of: ".") else { return entry }
        let first = entry[..<dot]
        let isTeam = first.count == 10 && first.allSatisfy { $0.isLetter || $0.isNumber } && first.contains(where: \.isNumber)
        return isTeam || first.lowercased() == "group" ? String(entry[entry.index(after: dot)...]) : entry
    }

    // MARK: Names

    private func matchByName(_ entry: String, in place: TracePlace) -> Match? {
        guard place.knowsNames else { return nil }
        // `Figma-2025-12-20-183045.ips` and `Figma_A1B2.plist`: a report about a crash. Helpers crash under the name of their
        // app: `Google Chrome Helper (Renderer)_A1B2.plist`.
        if place.kind == .logs, let cut = entry.firstIndex(where: { $0 == "-" || $0 == "_" }), entry[cut...].contains(where: \.isNumber),
           let match = matchByFullName(entry[..<cut].components(separatedBy: " helper")[0]) { return match }
        if place.kind == .launch { return matchByFullName(Leftovers.withoutKnownEndings(entry)) }
        return matchByFullName(entry) ?? resemblance(entry)
    }

    private func matchByFullName(_ name: String) -> Match? {
        guard own.names.contains(name) else { return nil }
        return others.first { $0.names.contains(name) }.map { Match(doubt: .shared($0.title)) } ?? .certain
    }

    /// `Adobe/Lightroom` is not Lightroom's while Lightroom Classic is installed: it was there first.
    private func matchByShortName(_ name: String) -> Match? {
        guard own.shortNames.contains(name) else { return nil }
        let rival = others.first { other in other.names.union(other.shortNames).contains { $0 == name || Self.begins($0, with: name) } }
        return rival.map { Match(doubt: .shared($0.title)) } ?? .certain
    }

    private func resemblance(_ entry: String) -> Match? {
        // Somebody else's for certain, however much it resembles ours.
        if others.contains(where: { $0.names.contains(entry) || Self.longest(of: $0.claims, for: entry) != nil }) { return nil }
        return own.names.contains { $0.count > 3 && Self.begins(entry, with: $0) } ? Match(doubt: .resemblance) : nil
    }

    private static func begins(_ text: String, with name: String) -> Bool {
        text.hasPrefix(name) && text.dropFirst(name.count).first.map { " -_.".contains($0) } == true
    }

    private static func marks(of app: InstalledApp) -> Marks {
        let names = Set(([app.name] + app.otherNames).map(folded))
        let vendors = vendors(of: app)
        // "Google Chrome" is kept under Google/Chrome.
        let shortNames = names.compactMap { name -> String? in
            let words = name.split(separator: " ", maxSplits: 1)
            return words.count == 2 && vendors.contains(String(words[0])) ? String(words[1]) : nil
        }
        func telling(_ names: some Sequence<String>) -> Set<String> { Set(names.filter { $0.count > 2 && !generic.contains($0) }) }
        return Marks(
            title: app.name, claims: ([app.bundleID] + app.partIDs).map(folded).filter { $0.contains(".") && !isOfMacOS($0) },
            names: telling(names), shortNames: telling(shortNames), groups: Set(app.groups.map(folded))
        )
    }

    private static func vendors(of app: InstalledApp) -> Set<String> {
        var vendors: Set<String> = []
        let parts = folded(app.bundleID).split(separator: ".").map(String.init)
        if parts.count > 2 { vendors.insert(parts[1]) }
        let words = folded(app.name).split(separator: " ")
        if words.count > 1 { vendors.insert(String(words[0])) }
        return vendors.filter { $0.count > 2 && $0 != "apple" }
    }

    /// The disk does not tell `Music` from `music`, nor a long s from a short one, so neither does anybody here.
    public static func folded(_ text: String) -> String { text.precomposedStringWithCompatibilityMapping.lowercased() }

    /// Names that say nothing about whose folder it is.
    private static let generic: Set<String> = [
        "app", "application", "applications", "electron", "helper", "launcher", "update", "updater", "installer", "uninstaller", "agent", "daemon",
        "main", "data", "cache", "caches", "logs", "default", "shared", "java", "python", "node", "node.js", "server", "client", "desktop", "test",
        "google", "microsoft", "adobe", "apple", "jetbrains", "mozilla", "yandex",
    ]

    // MARK: macOS

    /// What macOS itself keeps in the folders where apps leave files. An app that happens to be called "Music" or "Dock" does
    /// not get it. `MobileSync` holds the backups of the iPhone.
    public static func isOfMacOS(_ entry: String) -> Bool {
        let name = folded(entry)
        if system.contains(name) || name.hasPrefix(".") { return true }
        let family = Leftovers.withoutKnownEndings(withoutTeam(name)).split(separator: ".").prefix(2).joined(separator: ".")
        return families.contains(family)
    }

    /// `is.workflow` is Shortcuts, which Apple has bought together with its identifier.
    private static let families: Set<String> = ["com.apple", "is.workflow", "org.cups", "org.swift", "org.openbsd", "com.openssh", "com.oracle"]

    private static let system: Set<String> = [
        "addressbook", "accounts", "animoji", "app store", "assistant", "books", "byhost", "callhistorydb", "callhistorytransactions", "clouddocs",
        "cloudkit", "contacts", "controlcenter", "crashreporter", "diagnosticreports", "differentialprivacy", "dock", "facetime", "familycircle",
        "fileprovider", "finder", "gamekit", "geoservices", "homeenergyd", "icdd", "icloud", "identityservicesd", "knowledge", "locationaccessstored",
        "mail", "maps", "messages", "metadata", "mobilesync", "music", "networkserviceproxy", "news", "notes", "passkit", "photos", "podcasts",
        "preview", "quicklook", "reminders", "safari", "shortcuts", "siri", "siritts", "stickersd", "stocks", "syncservices", "systemconfiguration",
        "temporaryitems", "transparencyd", "tv", "videosubscriptionsd", "xcode",
    ]
}

/// Folders that hold what a person made or bought, not what an app can make again.
public nonisolated enum Precious {
    static func isKnown(_ name: String, vendor: String?, kind: Trace.Kind) -> Bool {
        // The history of every edit lives in the caches of the JetBrains editors, and Toolbox keeps the editors themselves.
        if vendor == "jetbrains" { return kind == .cache || name == "toolbox" }
        guard kind == .data || kind == .container else { return false }
        let bare = TraceRules.withoutTeam(name)
        return names.contains { bare == $0 || bare.hasPrefix($0 + ".") }
    }

    /// A folder of data as large as this is worth a look, whatever its name.
    public static let size: Int64 = 2_000_000_000

    private static let names: Set<String> = [
        "postgres", "com.postgresapp.postgres2", "com.docker.docker", "com.docker", "docker desktop", "com.utmapp.utm", "virtualbox", "parallels",
        "com.vmware.fusion", "vmware fusion", "net.shinyfrog.bear", "imazing", "com.digidna.imazing", "steam", "minecraft", "prismlauncher", "crossover",
        "whisky", "anki2", "ollama", "lm studio", "obsidian", "zotero", "keepassxc", "bitwarden", "signal", "whatsapp", "net.whatsapp.whatsapp",
        "ableton", "logic", "dayone", "com.bloombuilt.dayone-mac", "things3", "com.culturedcode.thingsmac",
    ]
}

/// Files of apps that are gone.
public nonisolated enum Leftovers {
    /// The identifier an entry is named after. `nil` when the entry does not look like it belongs to an app, or belongs
    /// to macOS.
    public static func identifier(in entry: String) -> String? {
        guard !TraceRules.isOfMacOS(entry) else { return nil }
        let name = withoutKnownEndings(TraceRules.withoutTeam(entry))
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 2 && !parts.contains("") && !name.contains(" ") && roots.contains(parts[0].lowercased()) ? name : nil
    }

    /// Without what macOS and frameworks append to an identifier.
    public static func withoutKnownEndings(_ entry: String) -> String {
        var name = entry
        while true {
            if let ending = endings.first(where: { name.lowercased().hasSuffix($0) }) {
                name = String(name.dropLast(ending.count))
            } else if let dot = name.lastIndex(of: "."), UUID(uuidString: String(name[name.index(after: dot)...])) != nil {
                // `ByHost` files carry the number of the Mac.
                name = String(name[..<dot])
            } else {
                return name
            }
        }
    }

    private static let endings = [".plist", ".savedstate", ".binarycookies", ".lockfile", ".shipit", ".helper"]

    /// What identifiers begin with. Without it files such as `foo.bar.baz` would count.
    private static let roots: Set<String> = [
        "com", "org", "net", "io", "ru", "me", "app", "dev", "co", "us", "de", "fr", "uk", "eu", "tv", "ai", "in", "jp", "cn", "ch", "nl", "se",
        "is", "to", "ly", "fm", "gg", "sh", "im", "pro", "info", "edu", "at", "pl", "it", "es", "cz", "ua", "by", "kz", "design", "xyz", "so", "one",
    ]
}
