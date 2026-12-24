import CoreAudio
import Foundation
import RicassoCore

/// A thin wrapper over the C functions of Core Audio: a device, a process, a tap or the system itself.
nonisolated struct AudioObject: Hashable, Sendable {
    let id: AudioObjectID

    static let system = AudioObject(id: AudioObjectID(kAudioObjectSystemObject))

    typealias Selector = AudioObjectPropertySelector
    typealias Scope = AudioObjectPropertyScope

    static func address(_ selector: Selector, _ scope: Scope = kAudioObjectPropertyScopeGlobal, _ element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    func canSet(_ selector: Selector, _ scope: Scope = kAudioObjectPropertyScopeGlobal, element: UInt32 = kAudioObjectPropertyElementMain) -> Bool {
        var address = Self.address(selector, scope, element)
        var flag = DarwinBoolean(false)
        return AudioObjectHasProperty(id, &address) && AudioObjectIsPropertySettable(id, &address, &flag) == noErr && flag.boolValue
    }

    /// Plain C values only: numbers and structures of numbers.
    func value<Value: BitwiseCopyable>(
        _ selector: Selector, _ scope: Scope = kAudioObjectPropertyScopeGlobal, element: UInt32 = kAudioObjectPropertyElementMain, default fallback: Value
    ) -> Value {
        read(selector, scope, element: element, default: fallback) ?? fallback
    }

    func read<Value: BitwiseCopyable>(
        _ selector: Selector, _ scope: Scope = kAudioObjectPropertyScopeGlobal, element: UInt32 = kAudioObjectPropertyElementMain, default initial: Value
    ) -> Value? {
        var address = Self.address(selector, scope, element)
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    func string(_ selector: Selector) -> String? {
        var address = Self.address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    func objects(_ selector: Selector, _ scope: Scope = kAudioObjectPropertyScopeGlobal) -> [AudioObject] {
        var address = Self.address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).map(AudioObject.init)
    }

    func set<Value: BitwiseCopyable>(
        _ selector: Selector, _ scope: Scope = kAudioObjectPropertyScopeGlobal, element: UInt32 = kAudioObjectPropertyElementMain, to value: Value
    ) throws {
        var address = Self.address(selector, scope, element)
        var value = value
        try check(AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value), L("свойство не меняется", "the property cannot be changed"))
    }

    /// Channels per stream, in the order the device lists them.
    func streamChannels(_ scope: Scope) -> [Int] {
        var address = Self.address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size >= MemoryLayout<AudioBufferList>.size else { return [] }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return [] }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).map { Int($0.mNumberChannels) }
    }

    /// Where a control lives: usually on the device as a whole, on some USB devices only on its separate channels.
    func controls(_ selector: Selector, _ scope: Scope) -> [UInt32] {
        if canSet(selector, scope) { return [kAudioObjectPropertyElementMain] }
        let channels = streamChannels(scope).reduce(0, +)
        guard channels > 0 else { return [] }
        return (1...UInt32(channels)).filter { canSet(selector, scope, element: $0) }
    }
}

nonisolated struct AudioError: LocalizedError, Equatable {
    let action: String
    let status: OSStatus

    var errorDescription: String? { status == noErr ? action : "\(action) (\(Self.code(status)))" }

    /// Core Audio packs four letters into a number: `!obj`, `nope`, `who?`.
    static func code(_ status: OSStatus) -> String {
        let bytes = withUnsafeBytes(of: status.bigEndian, Array.init)
        guard bytes.allSatisfy({ (32..<127).contains($0) }) else { return String(status) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

nonisolated func check(_ status: OSStatus, _ action: String) throws {
    guard status == noErr else { throw AudioError(action: action, status: status) }
}

/// Calls back on the main thread when a property changes. Stops when released.
///
/// Uses the plain C function on purpose. The variant with a block cannot be undone from Swift: every call wraps the
/// closure into a new block, Core Audio does not recognize it, and a "removed" listener goes on firing.
final class AudioListener {
    private let object: AudioObject
    private let selector: AudioObject.Selector
    private let scope: AudioObject.Scope
    private let onChange: () -> Void
    private let ticket: Int

    /// Core Audio may call once more while a listener is being removed. It gets a number, not a pointer, and a number
    /// nobody answers to is harmless.
    private static var listeners: [Int: Weak] = [:]
    private static var lastTicket = 0

    private struct Weak { weak var listener: AudioListener? }

    init(_ object: AudioObject, _ selector: AudioObject.Selector, _ scope: AudioObject.Scope = kAudioObjectPropertyScopeGlobal, onChange: @escaping () -> Void) {
        self.object = object
        self.selector = selector
        self.scope = scope
        self.onChange = onChange
        Self.lastTicket += 1
        ticket = Self.lastTicket
        Self.listeners[ticket] = Weak(listener: self)
        var address = AudioObject.address(selector, scope)
        AudioObjectAddPropertyListener(object.id, &address, Self.callback, UnsafeMutableRawPointer(bitPattern: ticket))
    }

    isolated deinit {
        var address = AudioObject.address(selector, scope)
        AudioObjectRemovePropertyListener(object.id, &address, Self.callback, UnsafeMutableRawPointer(bitPattern: ticket))
        Self.listeners[ticket] = nil
    }

    private nonisolated static let callback: AudioObjectPropertyListenerProc = { _, _, _, context in
        let ticket = Int(bitPattern: context)
        DispatchQueue.main.async { MainActor.assumeIsolated { listeners[ticket]?.listener?.onChange() } }
        return noErr
    }
}

/// Core Audio reports one event as a burst of notifications. This turns a burst into one call.
final class Coalescer {
    private var isPending = false
    private let delay: Duration
    private let action: () -> Void

    init(delay: Duration = .milliseconds(30), _ action: @escaping () -> Void) {
        self.delay = delay
        self.action = action
    }

    func signal() {
        guard !isPending else { return }
        isPending = true
        Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            isPending = false
            action()
        }
    }
}
