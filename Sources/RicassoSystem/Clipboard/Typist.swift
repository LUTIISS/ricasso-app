import AppKit
import ApplicationServices
import RicassoCore

/// Presses Command-C and Command-V in the app in front. macOS allows it only with the Accessibility permission.
public enum Typist {
    public static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Shows the system dialog that leads to the right place in System Settings.
    public static func ask() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private static let keyC: CGKeyCode = 8
    private static let keyV: CGKeyCode = 9
    private static let command: CGKeyCode = 55

    public static func copy() async { await press(keyC) }
    public static func paste() async { await press(keyV) }

    private static func press(_ key: CGKeyCode) async {
        await waitForModifiers()
        let source = CGEventSource(stateID: .privateState)
        for stroke in strokes(with: key) { stroke.event(from: source)?.post(tap: .cgSessionEventTap) }
    }

    struct Stroke: Equatable {
        let key: CGKeyCode
        let isDown: Bool
        let flags: CGEventFlags

        func event(from source: CGEventSource?) -> CGEvent? {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = flags
            return event
        }
    }

    /// Command is pressed and let go like on a keyboard. A letter that only claims to be pressed together with it leaves
    /// Command pressed in the eyes of macOS, and the next click of another tool is a Command-click.
    static func strokes(with key: CGKeyCode) -> [Stroke] {
        [
            Stroke(key: command, isDown: true, flags: .maskCommand), Stroke(key: key, isDown: true, flags: .maskCommand),
            Stroke(key: key, isDown: false, flags: .maskCommand), Stroke(key: command, isDown: false, flags: []),
        ]
    }

    /// The shortcut that brought us here is still held down. Command-V together with a held Control is another command.
    private static func waitForModifiers() async {
        for _ in 0..<60 {
            let held = CGEventSource.flagsState(.combinedSessionState).intersection([.maskControl, .maskAlternate, .maskShift, .maskCommand])
            if held.isEmpty { return }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }
}

/// Replaces the selected text in any app, and leaves the pasteboard as it was.
public final class SelectionEditor {
    public enum Outcome: Equatable {
        case replaced(String)
        case nothingSelected, nothingToChange
        /// The previous one is still under way.
        case busy
        /// macOS does not let the app read the pasteboard, so it could not be given back either.
        case noAccess
    }

    private let pasteboard: NSPasteboard
    private let watcher: PasteboardWatcher
    private let copy: @MainActor () async -> Void
    private let paste: @MainActor () async -> Void
    private var isBusy = false

    public init(
        pasteboard: NSPasteboard = .general, watcher: PasteboardWatcher,
        copy: @escaping @MainActor () async -> Void = Typist.copy, paste: @escaping @MainActor () async -> Void = Typist.paste
    ) {
        self.pasteboard = pasteboard
        self.watcher = watcher
        self.copy = copy
        self.paste = paste
    }

    public func edit(_ change: (String) -> String?) async -> Outcome {
        await borrow { before in
            await copy()
            guard let text = await copiedText(after: before) else { return .nothingSelected }
            guard let changed = change(text), changed != text else { return .nothingToChange }
            await put(ClipContents(text: changed))
            return .replaced(changed)
        }
    }

    /// Pastes something else than the pasteboard holds.
    @discardableResult
    public func paste(_ contents: ClipContents) async -> Outcome {
        await borrow { _ in
            await put(contents)
            return .replaced(contents.plainText ?? "")
        }
    }

    private func put(_ contents: ClipContents) async {
        Pasteboard.write(contents, to: pasteboard, isPassing: true)
        await paste()
        // The app reads the pasteboard when it gets to the keystroke. Taking it back too early would paste the old contents.
        try? await Task.sleep(for: .milliseconds(350))
    }

    // MARK: Borrowing the pasteboard

    private func borrow(_ work: (Int) async -> Outcome) async -> Outcome {
        guard !isBusy else { return .busy }
        guard watcher.access == .allowed else { return .noAccess }
        isBusy = true
        defer { isBusy = false }

        watcher.pause()
        let before = pasteboard.changeCount
        let isSensitive = Pasteboard.isSensitive(pasteboard)
        // A copy from the iPhone would have to be fetched first, with a window from macOS. It stays on the phone anyway.
        let isRemote = Pasteboard.types(on: pasteboard).contains("com.apple.is-remote-clipboard")
        let saved = isRemote ? nil : Pasteboard.read(pasteboard, limit: .max, patience: 3)

        let outcome = await work(before)

        // Untouched: rewriting it would only cost the owner their pasteboard. Changed by somebody else in the meantime:
        // that is a new copy, and it is worth more than the old one.
        let after = pasteboard.changeCount
        guard after != before else {
            watcher.resume(seen: before)
            return outcome
        }
        guard after == lastOwnChange(since: before) else {
            watcher.resume(seen: before)
            return outcome
        }
        if let saved {
            Pasteboard.write(saved, to: pasteboard, isSensitive: isSensitive)
        } else if !isRemote {
            pasteboard.clearContents()
        }
        watcher.resume(seen: pasteboard.changeCount)
        return outcome
    }

    /// Changes we are behind: the selection copied by the app on our order, or our own text on its way to the app.
    private var ownChanges: Set<Int> = []

    private func lastOwnChange(since before: Int) -> Int? {
        let last = Pasteboard.types(on: pasteboard).contains(PasteboardType.ownMark) ? pasteboard.changeCount : ownChanges.max()
        ownChanges = []
        return last
    }

    /// The counter moves before the text is there, so the text itself is waited for.
    private func copiedText(after count: Int) async -> String? {
        for _ in 0..<40 {
            if pasteboard.changeCount != count, let text = pasteboard.string(forType: .string), !text.isEmpty {
                ownChanges.insert(pasteboard.changeCount)
                return text
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
        if pasteboard.changeCount != count { ownChanges.insert(pasteboard.changeCount) }
        return nil
    }
}
