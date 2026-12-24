import Foundation
import RicassoCore

/// The right to flip the sleep switch without a password every time.
///
/// It is one rule for `sudo` that allows this user exactly two commands: `pmset -a disablesleep 0` and `... 1`. The rule
/// is checked by `visudo` before it is put in place, because a broken rule would lock `sudo` for the whole Mac.
public final class AdministratorConsent {
    private let userID: uid_t
    private let folder: String

    public init(userID: uid_t = getuid(), folder: String = "/etc/sudoers.d") {
        self.userID = userID
        self.folder = folder
    }

    /// `sudo` skips files with a dot in the name, so the user is identified by number.
    var rulePath: String { "\(folder)/ricasso-\(userID)" }
    var isBroken = false

    nonisolated static func command(disabled: Bool) -> [String] { ["/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"] }

    var rule: String {
        let commands = [false, true].map { Self.command(disabled: $0).joined(separator: " ") }.joined(separator: ", ")
        return "#\(userID) ALL=(root) NOPASSWD: \(commands)"
    }

    public var isGiven: Bool { !isBroken && FileManager.default.fileExists(atPath: rulePath) }

    var installScript: String {
        """
        set -e; file=$(/usr/bin/mktemp /tmp/ricasso.XXXXXX); trap '/bin/rm -f "$file"' EXIT; \
        /usr/bin/printf '%s\\n' '# Lets Ricasso turn sleep off and on. Nothing else.' '\(rule)' > "$file"; \
        /usr/sbin/visudo -cf "$file" > /dev/null; \
        /usr/bin/install -d -m 0755 -o root -g wheel '\(folder)'; \
        /usr/bin/install -m 0440 -o root -g wheel "$file" '\(rulePath)'
        """
    }

    var removeScript: String { "/usr/bin/pmset -a disablesleep 0; /bin/rm -f '\(rulePath)'" }

    public func ask() async throws {
        if let error = await AdministratorErrand.giveConsent.send() { throw error }
        isBroken = false
        guard isGiven else { throw PowerError.rule(L("файла нет на месте", "the file is gone")) }
    }

    /// Gives sleep back in the same breath: without the rule nobody could do it later.
    public func withdraw() async throws {
        if let error = await AdministratorErrand.withdrawConsent.send() { throw error }
    }

    func runSwitch(disabled: Bool) async throws {
        let result = await Shell.run("/usr/bin/sudo", ["-n"] + Self.command(disabled: disabled))
        guard result.status != 0 else { return }
        if result.errors.contains("password is required") || result.errors.contains("not allowed") { isBroken = true }
        throw PowerError.command(result.errors.isEmpty ? L("pmset ответил кодом \(result.status)", "pmset answered with code \(result.status)") : result.errors)
    }

    nonisolated static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

/// The third role of the executable: show the system password dialog, run one of three scripts as root, and leave.
///
/// The scripts are written here and nowhere else. What comes with the call are at most paths, and those are checked again.
public enum AdministratorErrand: Equatable {
    case giveConsent
    case withdrawConsent
    /// Out of the Trash, to where it was.
    case putBack([TrashResult.Move])

    static let cancelled: Int32 = 3

    var arguments: [String] {
        switch self {
        case .giveConsent: ["--ask-to-switch-sleep"]
        case .withdrawConsent: ["--stop-switching-sleep"]
        case .putBack(let moves): ["--put-back"] + moves.flatMap { [$0.to, $0.from] }
        }
    }

    public init?(arguments: [String]) {
        switch arguments.dropFirst().first {
        case "--ask-to-switch-sleep": self = .giveConsent
        case "--stop-switching-sleep": self = .withdrawConsent
        case "--put-back":
            let paths = Array(arguments.dropFirst(2))
            guard !paths.isEmpty, paths.count.isMultiple(of: 2) else { return nil }
            self = .putBack(stride(from: 0, to: paths.count, by: 2).map { TrashResult.Move(from: paths[$0 + 1], to: paths[$0]) })
        default: return nil
        }
    }

    /// The password dialog blocks whoever shows it. Timers, the battery floor and the mute key must not wait for it, so
    /// a second copy of the app shows the dialog and reports back. `nil` when all went well.
    func send() async -> (any Error)? {
        guard let executable = Bundle.main.executablePath else { return PowerError.rule(L("нет исполняемого файла", "there is no executable")) }
        let result = await Shell.run(executable, arguments, limit: nil)
        switch result.status {
        case 0: return nil
        case Self.cancelled: return CancellationError()
        default: return PowerError.rule(result.errors.isEmpty ? L("код \(result.status)", "code \(result.status)") : result.errors)
        }
    }

    /// Only from a Trash, and only to a place where Ricasso could have taken it from. Never over something that is there.
    static func putBackScript(_ moves: [TrashResult.Move], isAllowed: (String) -> Bool) -> String? {
        func shell(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let good = moves.filter { move in
            let isFromTrash = move.to.contains("/.Trash/") || move.to.contains("/.Trashes/")
            return isFromTrash && !move.to.split(separator: "/").contains("..") && isAllowed(move.from)
        }
        return good.isEmpty ? nil : good.map { "/bin/mv -n \(shell($0.to)) \(shell($0.from))" }.joined(separator: "; ")
    }

    var source: String {
        let consent = AdministratorConsent()
        let (script, prompt) = switch self {
        case .giveConsent:
            (consent.installScript, L("Ricasso просит разрешение выключать и включать сон этого Mac. Больше оно ничего не позволяет. Пароль нужен один раз.", "Ricasso asks for permission to switch the sleep of this Mac off and on. It allows nothing else. The password is needed once."))
        case .withdrawConsent:
            (consent.removeScript, L("Ricasso вернёт обычный сон и уберёт разрешение его переключать.", "Ricasso will bring back normal sleep and remove the permission to switch it."))
        case .putBack(let moves):
            (Self.putBackScript(moves, isAllowed: ProgramsOnDisk().isAllowed) ?? "exit 1", L("Ricasso вернёт файлы из Корзины туда, где они лежали.", "Ricasso will put the files from the Trash back where they were."))
        }
        return "do shell script \(AdministratorConsent.quoted(script)) with prompt \(AdministratorConsent.quoted(prompt)) with administrator privileges"
    }

    /// The exit code of the process.
    public func run() -> Int32 {
        var details: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&details)
        guard let details else { return 0 }
        if details[NSAppleScript.errorNumber] as? Int == -128 { return Self.cancelled }
        FileHandle.standardError.write(Data((details[NSAppleScript.errorMessage] as? String ?? L("неизвестная ошибка", "unknown error")).utf8))
        return 1
    }
}
