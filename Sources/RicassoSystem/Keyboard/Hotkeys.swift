import Carbon.HIToolbox
import Foundation
import RicassoCore

/// Shortcuts that work in every app. Needs no permission: macOS delivers only the combinations we ask for.
@MainActor public final class Hotkeys {
    public enum Failure: Error, Equatable {
        /// Another app holds this combination.
        case taken
        case refused(OSStatus)
    }

    private var registered: [Command: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private let onPress: (Command) -> Void

    private static let signature = OSType(0x52494353) // RICS

    public init(onPress: @escaping (Command) -> Void) {
        self.onPress = onPress
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr, id.signature == 0x52494353, Command.allCases.indices.contains(Int(id.id)) else { return OSStatus(eventNotHandledErr) }
            let hotkeys = Unmanaged<Hotkeys>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotkeys.onPress(Command.allCases[Int(id.id)]) }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    isolated deinit {
        registered.values.forEach { UnregisterEventHotKey($0) }
        if let handler { RemoveEventHandler(handler) }
    }

    /// `nil` frees the combination.
    public func set(_ shortcut: Shortcut?, for command: Command) throws(Failure) {
        if let old = registered.removeValue(forKey: command) { UnregisterEventHotKey(old) }
        guard let shortcut else { return }
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: UInt32(Command.allCases.firstIndex(of: command) ?? 0))
        // Exclusively. Without that macOS says "yes" even when another app holds the combination, and then the key either
        // does nothing or works in both.
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers.carbon, id, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else { throw status == OSStatus(eventHotKeyExistsErr) ? .taken : .refused(status) }
        registered[command] = reference
    }
}

extension Shortcut.Modifiers {
    var carbon: UInt32 {
        var flags = 0
        if contains(.control) { flags |= controlKey }
        if contains(.option) { flags |= optionKey }
        if contains(.shift) { flags |= shiftKey }
        if contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }
}

/// The keyboard layouts switched on in System Settings.
public enum InputSources {
    /// Pairs the user's own Latin and Cyrillic layouts key by key. `nil` when one of the two is missing.
    public static func pairedLayout() -> KeyboardLayout? {
        let layouts = enabled()
        guard let latin = layouts.first(where: { $0.script == .latin }), let cyrillic = layouts.first(where: { $0.script == .cyrillic }) else { return nil }
        let latinKeys = characters(of: latin.source)
        let cyrillicKeys = characters(of: cyrillic.source)
        let pairs = latinKeys.compactMap { key, character in cyrillicKeys[key].map { (key, character, $0) } }.sorted { $0.0 < $1.0 }
        guard pairs.count > 30 else { return nil }
        return KeyboardLayout(latin: pairs.map(\.1), cyrillic: pairs.map(\.2))
    }

    /// After fixing the text the next words should come out right as well.
    public static func select(_ script: KeyboardLayout.Script) {
        guard let layout = enabled().first(where: { $0.script == script }) else { return }
        TISSelectInputSource(layout.source)
    }

    private struct Layout {
        let source: TISInputSource
        let script: KeyboardLayout.Script
    }

    private static func enabled() -> [Layout] {
        let filter = [kTISPropertyInputSourceType as String: kTISTypeKeyboardLayout as String] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else { return [] }
        return sources.compactMap { source in
            guard let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return nil }
            let languages = Unmanaged<CFArray>.fromOpaque(pointer).takeUnretainedValue() as? [String] ?? []
            guard let language = languages.first else { return nil }
            let isCyrillic = ["ru", "uk", "be", "bg", "sr", "mk", "kk"].contains(language)
            let isLatin = ["en", "de", "fr", "es", "it", "pt", "nl", "pl"].contains(language)
            return isCyrillic ? Layout(source: source, script: .cyrillic) : isLatin ? Layout(source: source, script: .latin) : nil
        }
    }

    /// What every key types, plain and with Shift. Keys are numbered so that plain and shifted never mix.
    private static func characters(of source: TISInputSource) -> [Int: Character] {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return [:] }
            var result: [Int: Character] = [:]
            // Letters and signs of the main block. Digits stay as they are in both layouts.
            for key in UInt16(0)...50 where ![36, 48, 49].contains(key) {
                for (offset, modifiers) in [(0, UInt32(0)), (1000, UInt32(shiftKey >> 8))] {
                    var deadKeys: UInt32 = 0
                    var length = 0
                    var buffer = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(
                        layout, key, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                        &deadKeys, buffer.count, &length, &buffer
                    )
                    guard status == noErr, length == 1, let scalar = Unicode.Scalar(buffer[0]), scalar.value > 32 else { continue }
                    result[Int(key) + offset] = Character(scalar)
                }
            }
            return result
        }
    }
}
