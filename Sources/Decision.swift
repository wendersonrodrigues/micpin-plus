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

    init(uid: String, name: String) {
        self.uid = uid
        self.name = name
    }

    init(_ mic: Mic) {
        self.init(uid: mic.uid, name: mic.name)
    }

    init(_ output: Output) {
        self.init(uid: output.uid, name: output.name)
    }

    // The UID wins over the whole list before any name is compared, so two
    // devices sharing a name are not confused while both are connected.
    func resolve(in mics: [Mic]) -> Mic? {
        mics.first { $0.uid == uid } ?? mics.first { $0.name == name }
    }

    /// Whether a stored entry and another reference mean the same device, by
    /// UID or because the entry now answers to that mic by name.
    func matches(_ other: DeviceRef, in mics: [Mic]) -> Bool {
        uid == other.uid || resolve(in: mics)?.uid == other.uid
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
    /// For a quick switch made with no automatic mic: what was in use before.
    var returnTo: DeviceRef?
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

    /// Identifies the reason in logs and to the user's eye: the end time of a
    /// temporary choice is not a change worth announcing.
    var key: String {
        switch self {
        case .paused: return "paused"
        case .quickSwitch: return "quickSwitch"
        case .temporary: return "temporary"
        case .untilDisconnect: return "untilDisconnect"
        case .rule(let outputName): return "rule: \(outputName)"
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
        return .backTo(home ?? state.override?.returnTo?.resolve(in: state.mics))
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

// MARK: - Editing the lists

/// Rules are replaced by exact output UID only: a namesake headset gets its own.
func savingRule(_ rule: Rule, in rules: [Rule]) -> [Rule] {
    var result = rules

    if let index = result.firstIndex(where: { $0.output.uid == rule.output.uid }) {
        result[index] = rule
    } else {
        result.append(rule)
    }

    return result
}

/// Removes every rule that could apply to this output, by name too, so it really
/// ends up without one.
func removingRules(for output: Output, from rules: [Rule]) -> [Rule] {
    rules.filter { $0.output.uid != output.uid && $0.output.name != output.name }
}

enum MicListState: Equatable {
    case reserve, unlisted, blocked
}

/// The ordered reserve and the mics never to use. A mic is in at most one.
struct MicLists: Equatable {
    var reserve: [DeviceRef]
    var blocked: [DeviceRef]

    func state(of ref: DeviceRef, in mics: [Mic]) -> MicListState {
        if blocked.contains(where: { $0.matches(ref, in: mics) }) {
            return .blocked
        }

        return reserve.contains { $0.matches(ref, in: mics) } ? .reserve : .unlisted
    }

    mutating func set(_ state: MicListState, for ref: DeviceRef, in mics: [Mic]) {
        // Already in the reserve: keep its place.
        guard state != self.state(of: ref, in: mics) else {
            return
        }

        reserve.removeAll { $0.matches(ref, in: mics) }
        blocked.removeAll { $0.matches(ref, in: mics) }

        switch state {
        case .reserve: reserve.append(ref)
        case .blocked: blocked.append(ref)
        case .unlisted: break
        }
    }

    /// Moves a mic to the top of the reserve, adding it if necessary.
    mutating func promote(_ ref: DeviceRef, in mics: [Mic]) {
        reserve.removeAll { $0.matches(ref, in: mics) }
        blocked.removeAll { $0.matches(ref, in: mics) }
        reserve.insert(ref, at: 0)
    }

    /// `destination` is the row the entry is dropped above, as a table reports it.
    mutating func move(from source: Int, to destination: Int) {
        guard reserve.indices.contains(source), (0...reserve.count).contains(destination) else {
            return
        }

        let ref = reserve.remove(at: source)
        reserve.insert(ref, at: destination > source ? destination - 1 : destination)
    }
}

struct MicRow: Equatable {
    var ref: DeviceRef
    var isConnected: Bool
    var state: MicListState
}

/// The reserve in order, then the other connected mics, then blocked mics that
/// are unplugged, so that they can still be unblocked.
func micRows(_ lists: MicLists, mics: [Mic]) -> [MicRow] {
    var rows = lists.reserve.map { ref in
        let mic = ref.resolve(in: mics)

        return MicRow(ref: mic.map(DeviceRef.init) ?? ref, isConnected: mic != nil, state: .reserve)
    }

    for mic in mics where !rows.contains(where: { $0.ref.uid == mic.uid }) {
        let ref = DeviceRef(mic)

        rows.append(MicRow(ref: ref, isConnected: true, state: lists.state(of: ref, in: mics)))
    }

    for ref in lists.blocked where ref.resolve(in: mics) == nil {
        rows.append(MicRow(ref: ref, isConnected: false, state: .blocked))
    }

    return rows
}

/// What the reserve holds before the user has touched it.
func defaultReserve(_ mics: [Mic]) -> [DeviceRef] {
    let builtIn = mics.first { $0.uid == "BuiltInMicrophoneDevice" }
        ?? mics.first { $0.transport == .builtIn }

    return builtIn.map { [DeviceRef($0)] } ?? []
}

// MARK: - User actions

extension State {
    var lists: MicLists {
        get { MicLists(reserve: reserve, blocked: blocked) }
        set {
            reserve = newValue.reserve
            blocked = newValue.blocked
        }
    }

    /// The user picked a mic: it becomes the choice for the current output, or
    /// the preferred one when there is no headset.
    mutating func choose(_ mic: Mic) {
        let ref = DeviceRef(mic)
        override = nil

        if let output, !output.isInternalSpeaker {
            rules = savingRule(Rule(output: DeviceRef(output), mic: ref), in: rules)
        } else if isBlocked(mic) {
            // Picking it once does not lift "never use automatically".
            override = Override(kind: .untilDisconnect, mic: ref, outputUID: output?.uid)
        } else {
            lists.promote(ref, in: mics)
        }

        rememberManual(ref)
        isPaused = false
    }

    /// Flips between the automatic mic and the alternative. nil means there
    /// was nothing to flip to and nothing changed.
    @discardableResult
    mutating func quickSwitch() -> QuickTarget? {
        let target = quickSwitchTarget(self)

        switch target {
        case .switchTo(let mic):
            // With nothing automatic to go back to, remember where we were.
            let previous = automatic(self).mic == nil ? currentMic.map(DeviceRef.init) : nil
            override = Override(kind: .quick, mic: DeviceRef(mic), outputUID: output?.uid,
                                returnTo: previous)
            rememberManual(DeviceRef(mic))
        case .backTo:
            override = nil
        case nil:
            break
        }

        return target
    }

    mutating func setListState(_ listState: MicListState, for ref: DeviceRef) {
        lists.set(listState, for: ref, in: mics)

        // The latest explicit wish wins: nothing keeps pointing at the mic.
        if listState == .blocked {
            rules.removeAll { $0.mic.matches(ref, in: mics) }

            if override?.mic.matches(ref, in: mics) == true {
                override = nil
            }
        }
    }

    /// A choice that ends by itself, at a date or with the device.
    mutating func useTemporarily(_ mic: Mic, _ kind: Override.Kind) {
        override = Override(kind: kind, mic: DeviceRef(mic), outputUID: output?.uid)
        rememberManual(DeviceRef(mic))
        isPaused = false
    }

    /// The mic to select once when a quick switch is over and nothing is
    /// automatic. After that the input is left to macOS.
    func returnMic(leaving override: Override) -> Mic? {
        guard override.kind == .quick, !isPaused, automatic(self).mic == nil else {
            return nil
        }

        return override.returnTo?.resolve(in: mics)
    }

    private mutating func rememberManual(_ ref: DeviceRef) {
        if let output {
            lastManual[output.uid] = ref
        }
    }

    /// Whether the mic the user wants right now is unplugged.
    var isWantedMicMissing: Bool {
        if let override, override.mic.resolve(in: mics) == nil {
            return true
        }

        guard let wanted = rule?.mic ?? reserve.first else {
            return false
        }

        return wanted.resolve(in: mics) == nil
    }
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
            guard state.now < end else {
                return .end
            }

            isBroken = isMissing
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

        guard state.now.timeIntervalSince(since) >= Self.period else {
            return .hold
        }

        // A timed choice is only suspended: decide() falls through until the
        // mic is back or the time is up.
        if case .until = override.kind {
            return .keep
        }

        return .end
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

// MARK: - Notices

/// What there is to say once things are quiet: the decision, if the input
/// really is what was decided. With nothing decided, whatever macOS picked.
func settledDecision(_ state: State) -> Decision? {
    let decision = decide(state)

    if let mic = decision.mic {
        return mic.uid == state.currentMicUID ? decision : nil
    }

    guard decision.reason == .nothingAvailable, let current = state.currentMic else {
        return nil
    }

    return Decision(mic: current, reason: .nothingAvailable)
}

/// Says when a saved input volume is due: once per activation of a mic. Never
/// otherwise, so a gain that a call app adjusts afterwards stays adjusted.
struct VolumeGate {
    private var active: String?

    /// Call only once things are quiet. Returns the mic whose volume is due.
    ///
    /// A mic counts as gone only if it is missing at such a moment: one that
    /// blinks out while its headset changes codec was never reconnected.
    mutating func settle(on uid: String?, connected: [String]) -> String? {
        if let active, !connected.contains(active) {
            self.active = nil
        }

        guard let uid, uid != active else {
            return nil
        }

        active = uid

        return uid
    }
}

/// Lets a notice through only when the mic or the reason for it has changed.
struct NoticeGate {
    private var last: (mic: String?, reason: String)?

    // The first decision only seeds the gate: launching is not a change.
    mutating func shouldAnnounce(_ decision: Decision) -> Bool {
        let previous = last
        let next = (mic: decision.mic?.uid, reason: decision.reason.key)
        last = next

        guard let previous else {
            return false
        }

        // Where the app chose nothing, only the mic itself is news.
        if decision.reason == .nothingAvailable {
            return previous.mic != next.mic
        }

        return previous != next
    }

    /// The next decision only seeds again.
    mutating func reset() {
        last = nil
    }
}

// MARK: - Sound quality

/// How a headset is playing: music mode, something in between, or call mode.
enum SoundQuality: Int {
    case call = 1
    case reduced = 2
    case full = 3

    init?(sampleRate: Double) {
        if sampleRate >= 44100 {
            self = .full
        } else if sampleRate > 16000 {
            self = .reduced
        } else if sampleRate > 0 {
            self = .call
        } else {
            return nil
        }
    }
}

/// What the output is doing right now.
struct Sound: Equatable {
    var sampleRate: Double
    /// Whether any app is using the mic of the output's own device.
    var isHeadsetMicInUse: Bool

    var quality: SoundQuality? { SoundQuality(sampleRate: sampleRate) }
}

extension Output {
    var isBluetoothHeadset: Bool {
        transport == .bluetooth && !isInternalSpeaker
    }
}

/// A headset left in call mode with no reason to be: nothing is using its mic
/// and it is not the input, where low quality would be expected.
func isSoundStuck(_ state: State, _ sound: Sound) -> Bool {
    guard let output = state.output, output.isBluetoothHeadset,
          let quality = sound.quality, quality != .full,
          !sound.isHeadsetMicInUse else {
        return false
    }

    guard let mic = pairedMic(for: output, in: state.mics) else {
        return true
    }

    return state.currentMicUID != mic.uid
}

/// Believes a stuck headset only if it is still stuck a while later: after a
/// real call macOS takes a few seconds to return to music mode.
struct StuckGate {
    static let confirmation: TimeInterval = 5

    private(set) var isStuck = false
    private var output: String?
    private var since: Date?
    private var isHushed = false

    /// When to look again, while the condition is seen but not yet confirmed.
    var confirmAt: Date? {
        isStuck ? nil : since?.addingTimeInterval(Self.confirmation)
    }

    /// Returns true once per episode, when it is time to say so.
    mutating func observe(_ isSeen: Bool, output uid: String?, at now: Date) -> Bool {
        if uid != output {
            self = StuckGate()
            output = uid
        }

        guard isSeen else {
            isStuck = false
            since = nil
            isHushed = false
            return false
        }

        let first = since ?? now
        since = first

        guard !isStuck, now.timeIntervalSince(first) >= Self.confirmation else {
            return false
        }

        isStuck = true

        return !isHushed
    }

    /// The user has just been told about this episode some other way.
    mutating func hush() {
        isHushed = true
    }
}

// MARK: - Trying the mic

/// Whether hearing yourself on this output is safe. Out of a loudspeaker the mic
/// would pick itself up and howl, and a screen's sound is a loudspeaker.
func canHearYourself(on output: Output?) -> Bool {
    guard let output, !output.isInternalSpeaker else {
        return false
    }

    switch output.transport {
    case .bluetooth, .usb, .builtIn: return true
    case .continuity, .virtual, .other: return false
    }
}

/// The level of a mic being tried, from the decibels CoreAudio reports, where 0
/// is as loud as it gets.
struct LevelMeter {
    enum Verdict: Equatable {
        case silent, low, good, high
    }

    /// Speech has gaps, so the verdict looks back this far.
    static let memory: TimeInterval = 2

    /// 0...1, for drawing.
    private(set) var fill: Double = 0
    private(set) var verdict = Verdict.silent
    private var peaks: [(at: Date, value: Double)] = []

    mutating func observe(average: Double, peak: Double, at now: Date) {
        fill = min(max((average + 54) / 54, 0), 1)

        peaks.removeAll { now.timeIntervalSince($0.at) > Self.memory }
        peaks.append((now, peak))

        switch peaks.map(\.value).max() ?? -.infinity {
        case ..<(-45): verdict = .silent
        case ..<(-24): verdict = .low
        case ..<(-2): verdict = .good
        default: verdict = .high
        }
    }
}

// MARK: - Updates

/// "1.10.2" from a release tag such as "plus-v1.10.2"; nil if it is not one.
func releaseVersion(inTag tag: String) -> String? {
    tag.range(of: "(?<=^plus-v)[0-9]+(\\.[0-9]+)*$", options: .regularExpression).map { String(tag[$0]) }
}

/// Compared number by number: 1.10 is newer than 1.9, and 1.2 is 1.2.0.
func isVersion(_ version: String, newerThan other: String) -> Bool {
    let left = version.split(separator: ".").map { Int($0) ?? 0 }
    let right = other.split(separator: ".").map { Int($0) ?? 0 }

    for index in 0..<max(left.count, right.count) {
        let a = index < left.count ? left[index] : 0
        let b = index < right.count ? right[index] : 0

        if a != b {
            return a > b
        }
    }

    return false
}

// MARK: - Bluetooth

/// The device address inside a CoreAudio UID such as "AA-BB-CC-DD-EE-78:output".
/// Strict, so that nothing but a Bluetooth device is ever disconnected.
func bluetoothAddress(in uid: String) -> String? {
    let pattern = "^([0-9A-F]{2}-){5}[0-9A-F]{2}(?=:|\\z)"

    return uid.range(of: pattern, options: [.regularExpression, .caseInsensitive]).map { String(uid[$0]) }
}
