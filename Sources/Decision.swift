import Foundation

// Which microphone should be the default input, decided from a plain snapshot.
//
// Nothing here talks to CoreAudio or reads a clock, so every rule can be tested
// with made-up devices and dates.

// MARK: - Devices

enum Transport: Equatable {
    case builtIn, bluetooth, usb, continuity, virtual, other
}

struct Mic: Equatable {
    var uid: String
    var name: String
    var transport: Transport
    var modelUID = ""
    var relatedUIDs: [String] = []
}

struct Output: Equatable {
    var uid: String
    var name: String
    var transport: Transport
    var modelUID = ""
    var relatedUIDs: [String] = []
    var isInternalSpeaker = false
}

/// A remembered device. The name is kept as a fallback: a receiver can come back
/// with a different UID after a firmware update or in another USB port.
struct DeviceRef: Codable, Equatable {
    var uid: String
    var name: String

    // The UID wins over the whole list before any name is compared, so two
    // devices sharing a name are not confused while both are connected.
    func resolve(in mics: [Mic]) -> Mic? {
        mics.first { $0.uid == uid } ?? mics.first { $0.name == name }
    }
}

// MARK: - State

struct Rule: Codable, Equatable {
    var output: DeviceRef
    var mic: DeviceRef
}

struct Override: Codable, Equatable {
    enum Kind: Codable, Equatable {
        case quick
        case until(Date)
        case untilDisconnect
    }

    var kind: Kind
    var mic: DeviceRef
    var outputUID: String?
}

struct State {
    var isPaused = false
    var mics: [Mic] = []
    var output: Output?
    var rules: [Rule] = []
    var reserve: [DeviceRef] = []
    var blocked: [DeviceRef] = []
    var override: Override?
    /// Keyed by output UID.
    var lastManual: [String: DeviceRef] = [:]
    var currentMicUID: String?
    var now: Date

    var currentMic: Mic? {
        mics.first { $0.uid == currentMicUID }
    }

    func isBlocked(_ mic: Mic) -> Bool {
        blocked.contains { $0.resolve(in: mics)?.uid == mic.uid }
    }

    var rule: Rule? {
        guard let output, !output.isInternalSpeaker else {
            return nil
        }

        return rules.first { $0.output.uid == output.uid }
            ?? rules.first { $0.output.name == output.name }
    }

    /// The overriding mic, if the override applies right now. Not applying is
    /// not the same as having ended: see `OverrideGrace`.
    var overrideMic: Mic? {
        guard let override, let mic = override.mic.resolve(in: mics) else {
            return nil
        }

        switch override.kind {
        case .quick:
            return output?.uid == override.outputUID ? mic : nil
        case .until(let end):
            return now < end ? mic : nil
        case .untilDisconnect:
            return mic
        }
    }
}

// MARK: - Decision

enum Reason: Equatable {
    case paused
    case quickSwitch
    case temporary(until: Date)
    case untilDisconnect
    case rule(outputName: String)
    case reserve
    case blockedFallback
    case nothingAvailable

    /// Identifies the reason for the user's purposes: the end time of a
    /// temporary choice is not a change worth announcing.
    var key: String {
        switch self {
        case .paused: return "paused"
        case .quickSwitch: return "quickSwitch"
        case .temporary: return "temporary"
        case .untilDisconnect: return "untilDisconnect"
        case .rule(let outputName): return "rule:\(outputName)"
        case .reserve: return "reserve"
        case .blockedFallback: return "blockedFallback"
        case .nothingAvailable: return "nothingAvailable"
        }
    }
}

struct Decision: Equatable {
    /// nil leaves the input as macOS set it.
    var mic: Mic?
    var reason: Reason
}

func decide(_ state: State) -> Decision {
    guard !state.isPaused else {
        return Decision(mic: nil, reason: .paused)
    }

    if let override = state.override, let mic = state.overrideMic {
        switch override.kind {
        case .quick:
            return Decision(mic: mic, reason: .quickSwitch)
        case .until(let end):
            return Decision(mic: mic, reason: .temporary(until: end))
        case .untilDisconnect:
            return Decision(mic: mic, reason: .untilDisconnect)
        }
    }

    // A blocked mic is allowed here: the user picked it for this output.
    if let output = state.output, let mic = state.rule?.mic.resolve(in: state.mics) {
        return Decision(mic: mic, reason: .rule(outputName: output.name))
    }

    for ref in state.reserve {
        if let mic = ref.resolve(in: state.mics), !state.isBlocked(mic) {
            return Decision(mic: mic, reason: .reserve)
        }
    }

    if let current = state.currentMic, state.isBlocked(current),
       let builtIn = state.mics.first(where: { $0.transport == .builtIn && !state.isBlocked($0) }) {
        return Decision(mic: builtIn, reason: .blockedFallback)
    }

    return Decision(mic: nil, reason: .nothingAvailable)
}

/// What would be chosen with no override and no pause.
func automatic(_ state: State) -> Decision {
    var plain = state
    plain.override = nil
    plain.isPaused = false

    return decide(plain)
}

// MARK: - Quick switch

enum QuickTarget: Equatable {
    case switchTo(Mic)
    case backTo(Mic?)
}

func quickSwitchTarget(_ state: State) -> QuickTarget? {
    guard !state.isPaused else {
        return nil
    }

    let home = automatic(state).mic
    let live = state.overrideMic

    if live != nil, state.override?.kind == .quick {
        return .backTo(home)
    }

    let other = alternativeMic(state, to: home ?? state.currentMic)

    // A temporary choice is left by going back, unless there is a third mic.
    if let live {
        guard let other, other.uid != live.uid else {
            return .backTo(home)
        }

        return .switchTo(other)
    }

    return other.map(QuickTarget.switchTo)
}

// The output's own mic comes before the reserve list: otherwise choosing the
// built-in mic as a headset's favourite would leave nothing to switch to.
private func alternativeMic(_ state: State, to reference: Mic?) -> Mic? {
    func differs(_ mic: Mic?) -> Mic? {
        mic?.uid == reference?.uid ? nil : mic
    }

    if let output = state.output {
        if let mic = differs(state.lastManual[output.uid]?.resolve(in: state.mics)) {
            return mic
        }

        // Allowed even when blocked: switching to it is a manual action.
        if let mic = differs(pairedMic(for: output, in: state.mics)) {
            return mic
        }
    }

    return state.reserve.lazy
        .compactMap { differs($0.resolve(in: state.mics)) }
        .first { !state.isBlocked($0) }
}

/// The microphone that belongs to the same device as an output. macOS often
/// lists the two halves of a headset separately, under different UIDs.
func pairedMic(for output: Output, in mics: [Mic]) -> Mic? {
    if let mic = mics.first(where: { $0.uid == output.uid }) {
        return mic
    }

    if let mic = mics.first(where: { output.relatedUIDs.contains($0.uid) || $0.relatedUIDs.contains(output.uid) }) {
        return mic
    }

    // Bluetooth halves differ only in the last ":" component of the UID.
    let stem = output.transport == .bluetooth ? uidStem(output.uid) : nil

    if let stem, let mic = mics.first(where: { $0.transport == .bluetooth && uidStem($0.uid) == stem }) {
        return mic
    }

    // Last resort, and only when unambiguous. A Bluetooth mic whose stem is
    // known to differ is another headset that happens to share the name.
    let namesakes = mics.filter {
        $0.name == output.name && $0.transport == output.transport
            && (stem == nil || uidStem($0.uid) == nil)
    }

    return namesakes.count == 1 ? namesakes.first : nil
}

private func uidStem(_ uid: String) -> String? {
    guard let colon = uid.lastIndex(of: ":"), colon != uid.startIndex else {
        return nil
    }

    return String(uid[..<colon])
}

// MARK: - Ending an override

/// Decides when an override is over, as opposed to merely not applying.
///
/// Bluetooth devices vanish and reappear when the codec changes, so a missing
/// mic or a changed output has to persist before it counts.
struct OverrideGrace {
    enum Verdict: Equatable {
        case keep
        /// Possibly over: change nothing and look again shortly.
        case hold
        /// Over. The caller discards the override, so it cannot come back.
        case end
    }

    static let period: TimeInterval = 0.9

    private var tracked: Override?
    private var brokenSince: Date?

    mutating func evaluate(_ state: State) -> Verdict {
        if state.override != tracked {
            tracked = state.override
            brokenSince = nil
        }

        guard let override = state.override else {
            return .keep
        }

        let isMissing = override.mic.resolve(in: state.mics) == nil
        let isBroken: Bool

        switch override.kind {
        case .until(let end):
            // A disconnected mic only suspends a timed choice.
            return state.now < end ? .keep : .end
        case .quick:
            isBroken = isMissing || state.output?.uid != override.outputUID
        case .untilDisconnect:
            isBroken = isMissing
        }

        guard isBroken else {
            brokenSince = nil
            return .keep
        }

        let since = brokenSince ?? state.now
        brokenSince = since

        return state.now.timeIntervalSince(since) >= Self.period ? .end : .hold
    }
}

// MARK: - Guards

/// Stops restoring the input when something else keeps taking it back, rather
/// than flipping it forever.
struct FightGuard {
    enum Verdict: Equatable {
        case restore
        /// Just gave up: tell the user, once.
        case announceStandDown
        case standDown
    }

    static let limit = 5
    static let window: TimeInterval = 5

    private(set) var isStandingDown = false
    private var restores: [Date] = []

    /// Call before each restore.
    mutating func attempt(at now: Date) -> Verdict {
        guard !isStandingDown else {
            return .standDown
        }

        restores.removeAll { now.timeIntervalSince($0) >= Self.window }

        guard restores.count < Self.limit else {
            isStandingDown = true
            return .announceStandDown
        }

        restores.append(now)

        return .restore
    }

    /// Something changed for real, so it is worth trying again.
    mutating func reset() {
        isStandingDown = false
        restores = []
    }
}

/// Lets a notice through only when the mic or the reason for it has changed.
struct NoticeGate {
    private var last: String?

    // The first decision only seeds the gate: launching is not a change.
    mutating func shouldAnnounce(_ decision: Decision) -> Bool {
        let key = "\(decision.mic?.uid ?? "")|\(decision.reason.key)"
        defer { last = key }

        return last != nil && last != key
    }
}
