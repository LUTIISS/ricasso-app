import Foundation
import Observation

/// Holds the chosen microphone and mutes all of them at once.
///
/// macOS likes to hand the microphone over to whatever was connected last, typically AirPods with their phone-quality
/// sound. The keeper tells such automatic switches from a person's choice and takes back only the automatic ones.
@Observable
public final class MicrophoneKeeper {
    /// Survives restarts. `mutedByUs` matters after a crash: those microphones are still muted and nobody else knows why.
    public nonisolated struct Memory: Codable, Equatable, Sendable {
        public var main: Choice?
        public var holdsMain = true
        public var isMuted = false
        public var mutedByUs: Set<String> = []

        public init() {}
    }

    /// Kept with its name, so that a microphone left at the office can still be named at home.
    public nonisolated struct Choice: Codable, Equatable, Sendable {
        public var id: String
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public nonisolated struct Leak: Equatable, Sendable {
        public var listener: String
        public var microphone: String
    }

    public private(set) var microphones: [Microphone] = []
    public private(set) var current: Microphone?
    public private(set) var listeners: [Listener] = []
    /// Used until it is disconnected, instead of the main one.
    public private(set) var pickedID: String?
    /// Something else keeps switching the microphone. Stopped arguing until this moment.
    public private(set) var restingUntil: Date?
    /// Muted here, but macOS says the current microphone is not, or the other way round.
    public private(set) var isCurrentMuted = false
    public private(set) var problem: String?
    /// A microphone that did not obey the mute key.
    public private(set) var disobedient: String?
    public private(set) var memory: Memory {
        didSet { if memory != oldValue { save(memory) } }
    }

    public var main: Choice? { memory.main }
    public var holdsMain: Bool { memory.holdsMain }
    public var isMuted: Bool { memory.isMuted || isCurrentMuted }
    public var isResting: Bool { restingUntil.map { $0 > now() } ?? false }

    /// Another account of this Mac is in front. The devices are shared, and the choice belongs to whoever sits there.
    public var isAway = false {
        didSet { if oldValue, !isAway { comeBack() } }
    }

    @ObservationIgnored private let system: any MicrophoneSystem
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let save: (Memory) -> Void
    @ObservationIgnored private var arrivals: [String: Date] = [:]
    @ObservationIgnored private var switchBacks: [Date] = []
    @ObservationIgnored private var remutes: [String: [Date]] = [:]
    /// Microphones that keep switching themselves on, and until when they are left alone.
    @ObservationIgnored private var stubborn: [String: Date] = [:]
    @ObservationIgnored private var lastCurrentID: String?
    @ObservationIgnored private var isWorking = false
    @ObservationIgnored private var hasStarted = false

    /// macOS switches to a new device within this time after it appears.
    static let arrivalWindow: TimeInterval = 5
    /// A headset that is put on takes the sound and the microphone within this time.
    static let headsetWindow: TimeInterval = 2
    static let argumentWindow: TimeInterval = 30
    static let argumentLimit = 4
    static let restTime: TimeInterval = 5 * 60

    public init(system: any MicrophoneSystem, memory: Memory = Memory(), now: @escaping () -> Date = { .now }, save: @escaping (Memory) -> Void = { _ in }) {
        self.system = system
        self.memory = memory
        self.now = now
        self.save = save
        system.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    // MARK: Choices

    /// Use this microphone now. The main one comes back when this one is disconnected.
    public func pick(_ id: Microphone.ID) {
        pickedID = id == memory.main?.id ? nil : id
        restingUntil = nil
        switchBacks = []
        select(id)
        refresh()
    }

    /// From now on this is the microphone to use.
    public func makeMain(_ id: Microphone.ID) {
        guard let microphone = microphones.first(where: { $0.id == id }) else { return }
        memory.main = Choice(id: id, name: microphone.name)
        pick(id)
    }

    public func setHoldsMain(_ holds: Bool) {
        memory.holdsMain = holds
        restingUntil = nil
        switchBacks = []
        refresh()
    }

    public func toggleMute() {
        setMuted(!isMuted)
    }

    public func setMuted(_ isMuted: Bool) {
        memory.isMuted = isMuted
        remutes = [:]
        stubborn = [:]
        problem = nil
        disobedient = nil
        refresh()
        if !isMuted, let current, system.isMuted(current.id) {
            // Muted before we came, in System Settings for example. The key says "on", so it has to be on.
            mute(false, current)
            isCurrentMuted = system.isMuted(current.id)
        }
    }

    // MARK: Following the system

    public func refresh() {
        // Our own changes come back as notifications in the middle of our work.
        guard !isWorking, !isAway else { return }
        isWorking = true
        defer { isWorking = false }

        noticeArrivals()
        listeners = system.listeners
        noticeSwitch()
        holdMicrophone()
        holdMute()

        let currentID = system.currentID
        current = microphones.first { $0.id == currentID }
        lastCurrentID = currentID
        isCurrentMuted = current.map { system.isMuted($0.id) } ?? false
        hasStarted = true
    }

    /// What changed while another account was in front is not a choice made in this one.
    private func comeBack() {
        lastCurrentID = system.currentID
        arrivals = [:]
        refresh()
    }

    private func noticeArrivals() {
        let found = system.microphones
        let before = Set(microphones.map(\.id))
        // Whatever was here before the first look has been here for long.
        if hasStarted { for microphone in found where !before.contains(microphone.id) { arrivals[microphone.id] = now() } }
        if found != microphones { microphones = found }
        let present = Set(found.map(\.id))
        arrivals = arrivals.filter { present.contains($0.key) }
        if let pickedID, !present.contains(pickedID) { self.pickedID = nil }
        if let main = memory.main, let renamed = found.first(where: { $0.id == main.id }), renamed.name != main.name {
            memory.main = Choice(id: main.id, name: renamed.name)
        }
    }

    /// The microphone changed, and it was not us. macOS on its own, or a person in System Settings?
    private func noticeSwitch() {
        guard hasStarted, let id = system.currentID, id != lastCurrentID else { return }
        let hasJustArrived = arrivals[id].map { now().timeIntervalSince($0) < Self.arrivalWindow } ?? false
        let hasLostPrevious = lastCurrentID.map { last in !microphones.contains { $0.id == last } } ?? true
        // AirPods can lie connected for an hour and take over when they are put on. Then the sound moves with them,
        // while a person who picks a microphone moves nothing else.
        let name = microphones.first { $0.id == id }?.name
        let followsHeadset = system.outputSwitch.map { $0.name == name && now().timeIntervalSince($0.date) < Self.headsetWindow } ?? false
        if !hasJustArrived, !hasLostPrevious, !followsHeadset {
            pickedID = id == memory.main?.id ? nil : id
        }
    }

    /// The microphone that should be in use, or `nil` when it is up to macOS.
    private var wantedID: String? {
        guard memory.holdsMain, let main = memory.main else { return nil }
        if let pickedID { return pickedID }
        guard let microphone = microphones.first(where: { $0.id == main.id }) else { return nil }
        // Holding on to it would mean recording silence.
        if microphone.kind == .builtIn, system.isLidClosed { return nil }
        return main.id
    }

    private func holdMicrophone() {
        guard let wantedID, system.currentID != wantedID, !isResting else { return }
        switchBacks = switchBacks.filter { now().timeIntervalSince($0) < Self.argumentWindow }
        guard switchBacks.count < Self.argumentLimit else {
            restingUntil = now().addingTimeInterval(Self.restTime)
            return
        }
        switchBacks.append(now())
        restingUntil = nil
        select(wantedID)
    }

    private func select(_ id: String) {
        do {
            try system.select(id)
            lastCurrentID = system.currentID
            problem = nil
        } catch {
            problem = L("Не получилось переключить микрофон: \(error.localizedDescription)", "Could not switch the microphone: \(error.localizedDescription)")
        }
    }

    // MARK: Mute

    private func holdMute() {
        if memory.isMuted {
            // Newly connected microphones are muted too, otherwise the first AirPods would give the voice away.
            for microphone in microphones where microphone.canMute && !system.isMuted(microphone.id) && !isStubborn(microphone.id) {
                if memory.mutedByUs.contains(microphone.id) { remutes[microphone.id, default: []].append(now()) }
                mute(true, microphone)
            }
        } else {
            for microphone in microphones where memory.mutedByUs.contains(microphone.id) { mute(false, microphone) }
        }
    }

    /// Some calls unmute their microphone themselves. Arguing with them forever would only make the sound stutter.
    private func isStubborn(_ id: String) -> Bool {
        if let until = stubborn[id] {
            if now() < until { return true }
            stubborn[id] = nil
            remutes[id] = nil
        }
        let recent = (remutes[id] ?? []).filter { now().timeIntervalSince($0) < Self.argumentWindow }
        guard recent.count >= Self.argumentLimit else { return false }
        stubborn[id] = now().addingTimeInterval(Self.restTime)
        return true
    }

    private func mute(_ isMuted: Bool, _ microphone: Microphone) {
        do {
            try system.setMuted(isMuted, microphone.id)
            if isMuted { memory.mutedByUs.insert(microphone.id) } else { memory.mutedByUs.remove(microphone.id) }
        } catch {
            disobedient = microphone.name
            problem = isMuted ? L("\(microphone.name) не выключается.", "\(microphone.name) does not mute.") : L("\(microphone.name) не включается.", "\(microphone.name) does not unmute.")
        }
    }

    /// Apps that still hear something although the microphones are muted.
    public var leaks: [Leak] {
        guard memory.isMuted else { return [] }
        return listeners.flatMap { listener in
            microphones
                .filter { listener.microphoneIDs.contains($0.id) && !system.isMuted($0.id) }
                .map { Leak(listener: listener.name, microphone: $0.name) }
        }
    }

    /// Before the app quits: a muted microphone with no key to unmute it would be a trap.
    public func shutDown() {
        system.onChange = {}
        memory.isMuted = false
        for microphone in system.microphones where memory.mutedByUs.contains(microphone.id) { mute(false, microphone) }
    }
}

extension MicrophoneKeeper {
    /// Something went wrong with the choice of the microphone. The mute key speaks for itself.
    public var trouble: String? {
        if let problem { return problem }
        return isResting ? L("Другая программа всё время меняет микрофон. Ricasso перестал возвращать его на пять минут.", "Another app keeps changing the microphone. Ricasso has stopped bringing it back for five minutes.") : nil
    }

    public var title: String {
        if microphones.isEmpty { return L("Микрофона нет", "No microphone") }
        if let leak = leaks.first { return L("Выключен, но \(leak.listener) слышит", "Muted, but \(leak.listener) hears you") }
        if disobedient != nil { return isMuted ? L("Микрофон не выключился", "The microphone did not mute") : L("Микрофон не включился", "The microphone did not unmute") }
        return isMuted ? L("Микрофон выключен", "Microphone muted") : L("Микрофон включён", "Microphone on")
    }

    public var detail: String {
        if microphones.isEmpty { return L("Подключи любой, и он появится здесь.", "Connect any, and it will show up here.") }
        if let leak = leaks.first { return L("Через \(leak.microphone). Выключи и там.", "Through \(leak.microphone). Mute it there too.") }
        if disobedient != nil, let problem { return problem }
        if isMuted { return L("Никто ничего не слышит.", "Nobody hears a thing.") }
        if let main, let microphone = microphones.first(where: { $0.id == main.id }), microphone.kind == .builtIn, system.isLidClosed, current?.id == main.id {
            return L("Крышка закрыта, встроенный микрофон молчит.", "The lid is closed, and so is the built-in microphone.")
        }
        let names = Array(Set(listeners.map(\.name))).sorted()
        switch names.count {
        case 0: return L("Сейчас никто не слушает.", "Nobody is listening right now.")
        case 1: return L("Слушает \(names[0]).", "\(names[0]) is listening.")
        case 2: return L("Слушают \(names[0]) и \(names[1]).", "\(names[0]) and \(names[1]) are listening.")
        default: return L("Слушают \(names[0]) и ещё \(names.count - 1).", "\(names[0]) and \(names.count - 1) more are listening.")
        }
    }
}
