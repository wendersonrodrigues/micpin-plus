import Foundation

// A tiny runner: the Command Line Tools ship without XCTest.

var total = 0
var failures: [String] = []
var currentTest = ""

func test(_ name: String, _ body: () -> Void) {
    currentTest = name
    total += 1
    body()
}

func expect<T: Equatable>(_ actual: T, _ expected: T, line: UInt = #line) {
    if actual != expected {
        failures.append("""
        \(currentTest) (Tests/main.swift:\(line))
            expected: \(expected)
            actual:   \(actual)
        """)
    }
}

// MARK: - Fixtures

let builtIn = Mic(uid: "BuiltInMicrophoneDevice", name: "MacBook", transport: .builtIn,
                  relatedUIDs: ["BuiltInMicrophoneDevice", "BuiltInSpeakerDevice"])
let airPods = Mic(uid: "AA-11-22-33-44-55:input", name: "AirPods Pro", transport: .bluetooth,
                  modelUID: "2027 4c", relatedUIDs: ["AA-11-22-33-44-55:input"])
let soundcore = Mic(uid: "BB-11-22-33-44-55:input", name: "Soundcore", transport: .bluetooth,
                    modelUID: "0 0", relatedUIDs: ["BB-11-22-33-44-55:input"])
let fifineUID = "AppleUSBAudioEngine:fifine Microphone:fifine Microphone:REV1.0:"
let fifine = Mic(uid: fifineUID + "2", name: "fifine Microphone", transport: .usb,
                 relatedUIDs: [fifineUID + "2", fifineUID + "1"])
let iPhone = Mic(uid: "iPhone-Continuity-Mic", name: "iPhone", transport: .continuity)

let airPodsOut = Output(uid: "AA-11-22-33-44-55:output", name: "AirPods Pro", transport: .bluetooth,
                        modelUID: "2027 4c", relatedUIDs: ["AA-11-22-33-44-55:output"])
let soundcoreOut = Output(uid: "BB-11-22-33-44-55:output", name: "Soundcore", transport: .bluetooth,
                          modelUID: "0 0", relatedUIDs: ["BB-11-22-33-44-55:output"])
let fifineOut = Output(uid: fifineUID + "1", name: "fifine Microphone", transport: .usb,
                       relatedUIDs: [fifineUID + "2", fifineUID + "1"])
let speakers = Output(uid: "BuiltInSpeakerDevice", name: "Alto-falantes", transport: .builtIn,
                      relatedUIDs: ["BuiltInMicrophoneDevice", "BuiltInSpeakerDevice"],
                      isInternalSpeaker: true)
let monitor = Output(uid: "LG-HDMI", name: "LG", transport: .other, relatedUIDs: ["LG-HDMI"])

let everyMic = [builtIn, airPods, soundcore, fifine, iPhone]
let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

func ref(_ mic: Mic) -> DeviceRef { DeviceRef(uid: mic.uid, name: mic.name) }
func ref(_ output: Output) -> DeviceRef { DeviceRef(uid: output.uid, name: output.name) }
func rule(_ output: Output, _ mic: Mic) -> Rule { Rule(output: ref(output), mic: ref(mic)) }

func state(mics: [Mic] = everyMic, output: Output? = soundcoreOut, reserve: [Mic] = [builtIn],
           current: Mic? = builtIn, at seconds: TimeInterval = 0,
           _ change: (inout State) -> Void = { _ in }) -> State {
    var state = State(mics: mics, output: output, reserve: reserve.map(ref),
                      currentMicUID: current?.uid, now: start + seconds)
    change(&state)

    return state
}

func quick(_ mic: Mic, on output: Output) -> Override {
    Override(kind: .quick, mic: ref(mic), outputUID: output.uid)
}

func hour(_ mic: Mic) -> Override {
    Override(kind: .until(start + 3600), mic: ref(mic), outputUID: nil)
}

func untilDisconnect(_ mic: Mic) -> Override {
    Override(kind: .untilDisconnect, mic: ref(mic), outputUID: nil)
}

// MARK: - decide

test("paused does nothing, whatever else is set") {
    let paused = state {
        $0.isPaused = true
        $0.override = untilDisconnect(airPods)
        $0.rules = [rule(soundcoreOut, fifine)]
    }

    expect(decide(paused), Decision(mic: nil, reason: .paused))
}

test("override beats rule, rule beats reserve") {
    var s = state {
        $0.rules = [rule(soundcoreOut, fifine)]
        $0.override = untilDisconnect(airPods)
    }
    expect(decide(s), Decision(mic: airPods, reason: .untilDisconnect))

    s.override = nil
    expect(decide(s), Decision(mic: fifine, reason: .rule(outputName: "Soundcore")))

    s.rules = []
    expect(decide(s), Decision(mic: builtIn, reason: .reserve))
}

test("each override kind gives its own reason") {
    expect(decide(state { $0.override = quick(soundcore, on: soundcoreOut) }),
           Decision(mic: soundcore, reason: .quickSwitch))
    expect(decide(state { $0.override = hour(soundcore) }),
           Decision(mic: soundcore, reason: .temporary(until: start + 3600)))
}

test("override with a disconnected mic is not applied") {
    let s = state(mics: [builtIn]) { $0.override = untilDisconnect(airPods) }

    expect(decide(s), Decision(mic: builtIn, reason: .reserve))
}

test("a quick override applies only to its own output") {
    let s = state(output: airPodsOut) { $0.override = quick(soundcore, on: soundcoreOut) }

    expect(decide(s), Decision(mic: builtIn, reason: .reserve))
}

test("a timed override expires exactly at its date") {
    expect(decide(state(at: 3599.999) { $0.override = hour(airPods) }).mic, airPods)
    expect(decide(state(at: 3600) { $0.override = hour(airPods) }).mic, builtIn)
}

test("a suspended timed override resumes when the mic returns") {
    expect(decide(state(mics: [builtIn], at: 60) { $0.override = hour(airPods) }).mic, builtIn)
    expect(decide(state(at: 120) { $0.override = hour(airPods) }).mic, airPods)
}

test("the spec's example table") {
    let rules = [rule(soundcoreOut, builtIn), rule(airPodsOut, fifine)]
    func target(_ output: Output?, _ mics: [Mic] = everyMic) -> Mic? {
        decide(state(mics: mics, output: output, reserve: [iPhone, builtIn]) { $0.rules = rules }).mic
    }

    expect(target(soundcoreOut), builtIn)
    expect(target(airPodsOut), fifine)
    expect(target(airPodsOut, [builtIn, airPods, iPhone]), iPhone)
    expect(target(speakers), iPhone)
    expect(target(monitor, [builtIn]), builtIn)
    expect(target(nil, []), nil)
}

test("rules are ignored for the internal speakers and for no output") {
    let rules = [rule(speakers, airPods)]

    expect(decide(state(output: speakers) { $0.rules = rules }).reason, .reserve)
    expect(decide(state(output: nil) { $0.rules = rules }).reason, .reserve)
}

test("a rule with a disconnected mic falls through to the reserve") {
    let s = state(mics: [builtIn]) { $0.rules = [rule(soundcoreOut, fifine)] }

    expect(decide(s), Decision(mic: builtIn, reason: .reserve))
}

test("a rule may name a blocked mic") {
    let s = state {
        $0.rules = [rule(soundcoreOut, soundcore)]
        $0.blocked = [ref(soundcore)]
    }

    expect(decide(s).mic, soundcore)
}

test("the reserve skips disconnected and blocked mics, in order") {
    let s = state(mics: [builtIn, iPhone, fifine], reserve: [airPods, fifine, iPhone]) {
        $0.blocked = [ref(fifine)]
    }

    expect(decide(s), Decision(mic: iPhone, reason: .reserve))
}

test("a blocked current input falls back to the built-in mic") {
    let s = state(reserve: [], current: soundcore) { $0.blocked = [ref(soundcore)] }

    expect(decide(s), Decision(mic: builtIn, reason: .blockedFallback))
}

test("nothing is forced when the built-in mic is blocked too") {
    let s = state(reserve: [], current: soundcore) { $0.blocked = [ref(soundcore), ref(builtIn)] }

    expect(decide(s), Decision(mic: nil, reason: .nothingAvailable))
}

test("an empty reserve leaves an allowed input alone") {
    expect(decide(state(reserve: [], current: airPods)), Decision(mic: nil, reason: .nothingAvailable))
}

test("devices are matched by name when the UID changed") {
    let moved = Mic(uid: "other-port", name: fifine.name, transport: .usb)
    let newOut = Output(uid: "new:output", name: "Soundcore", transport: .bluetooth)
    let s = state(mics: [builtIn, moved], output: newOut) { $0.rules = [rule(soundcoreOut, fifine)] }

    expect(decide(s).mic, moved)
}

test("a UID match wins over an earlier namesake") {
    let namesake = Mic(uid: "CC:input", name: "Soundcore", transport: .bluetooth)

    expect(ref(soundcore).resolve(in: [namesake, soundcore]), soundcore)
}

test("automatic ignores the override and the pause") {
    let s = state {
        $0.isPaused = true
        $0.override = untilDisconnect(airPods)
    }

    expect(automatic(s), Decision(mic: builtIn, reason: .reserve))
}

// MARK: - quickSwitchTarget

test("quick switch is unavailable while paused") {
    expect(quickSwitchTarget(state { $0.isPaused = true }), nil)
}

test("quick switch goes to the headset's own mic") {
    expect(quickSwitchTarget(state()), .switchTo(soundcore))
}

test("quick switch prefers the last manual choice for this output") {
    let s = state {
        $0.lastManual = [soundcoreOut.uid: ref(fifine), airPodsOut.uid: ref(iPhone)]
    }

    expect(quickSwitchTarget(s), .switchTo(fifine))
}

test("own mic comes before the reserve when the last manual choice is the automatic one") {
    let s = state(reserve: [builtIn, fifine]) {
        $0.rules = [rule(soundcoreOut, builtIn)]
        $0.lastManual = [soundcoreOut.uid: ref(builtIn)]
    }

    expect(quickSwitchTarget(s), .switchTo(soundcore))
}

test("quick switch may use a blocked own mic") {
    expect(quickSwitchTarget(state { $0.blocked = [ref(soundcore)] }), .switchTo(soundcore))
}

test("quick switch uses the first other allowed reserve mic") {
    let s = state(output: speakers, reserve: [builtIn, fifine, iPhone]) { $0.blocked = [ref(fifine)] }

    expect(quickSwitchTarget(s), .switchTo(iPhone))
}

test("quick switch has no target with a single mic") {
    expect(quickSwitchTarget(state(mics: [builtIn], output: speakers)), nil)
}

test("a live quick override switches back to the automatic mic") {
    let s = state(current: soundcore) { $0.override = quick(soundcore, on: soundcoreOut) }

    expect(quickSwitchTarget(s), .backTo(builtIn))
}

test("a temporary override on the alternative switches back") {
    expect(quickSwitchTarget(state { $0.override = hour(soundcore) }), .backTo(builtIn))
}

test("a temporary override on a third mic switches to the alternative") {
    expect(quickSwitchTarget(state { $0.override = hour(fifine) }), .switchTo(soundcore))
}

test("a temporary override with no alternative switches back") {
    let s = state(mics: [builtIn, fifine], output: speakers) { $0.override = untilDisconnect(fifine) }

    expect(quickSwitchTarget(s), .backTo(builtIn))
}

test("with no automatic mic the current one is the reference") {
    let s = state(output: soundcoreOut, reserve: [], current: soundcore) {
        $0.lastManual = [soundcoreOut.uid: ref(fifine)]
    }

    expect(quickSwitchTarget(s), .switchTo(fifine))
    expect(quickSwitchTarget(state(mics: [soundcore], reserve: [], current: soundcore)), nil)
}

// MARK: - pairedMic

test("pairs by identical UID") {
    let headset = Mic(uid: "same", name: "A", transport: .usb)

    expect(pairedMic(for: Output(uid: "same", name: "B", transport: .usb), in: [builtIn, headset]), headset)
}

test("pairs by related devices") {
    expect(pairedMic(for: fifineOut, in: everyMic), fifine)
    expect(pairedMic(for: speakers, in: everyMic), builtIn)
}

test("pairs Bluetooth halves by UID stem") {
    expect(pairedMic(for: airPodsOut, in: everyMic), airPods)
    expect(pairedMic(for: soundcoreOut, in: everyMic), soundcore)
}

test("pairs a unique namesake with the same transport") {
    let mic = Mic(uid: "in-7", name: "Headset", transport: .usb)
    let output = Output(uid: "out-7", name: "Headset", transport: .usb)

    expect(pairedMic(for: output, in: [builtIn, mic]), mic)
}

test("ambiguous namesakes are not paired") {
    let mics = [Mic(uid: "in-1", name: "Headset", transport: .usb),
                Mic(uid: "in-2", name: "Headset", transport: .usb)]

    expect(pairedMic(for: Output(uid: "out", name: "Headset", transport: .usb), in: mics), nil)
}

test("same-named Bluetooth headsets are not cross-paired") {
    let first = Mic(uid: "11:input", name: "Buds", transport: .bluetooth)
    let second = Mic(uid: "22:input", name: "Buds", transport: .bluetooth)
    let secondOut = Output(uid: "22:output", name: "Buds", transport: .bluetooth)

    expect(pairedMic(for: secondOut, in: [first, second]), second)
    expect(pairedMic(for: secondOut, in: [first]), nil)
}

test("UIDs without a separator have no stem") {
    let mic = Mic(uid: "abc", name: "One", transport: .bluetooth)

    expect(pairedMic(for: Output(uid: "abd", name: "Two", transport: .bluetooth), in: [mic]), nil)
}

test("outputs without a mic pair with nothing") {
    expect(pairedMic(for: monitor, in: everyMic), nil)
}

// MARK: - OverrideGrace

// What the controller does: discard the override on .end.
func run(_ steps: [State], override: Override) -> [OverrideGrace.Verdict] {
    var grace = OverrideGrace()
    var active: Override? = override

    return steps.map { step in
        var s = step
        s.override = active
        let verdict = grace.evaluate(s)

        if verdict == .end {
            active = nil
        }

        return verdict
    }
}

test("no override is kept as is") {
    var grace = OverrideGrace()

    expect(grace.evaluate(state()), .keep)
}

test("a timed override ends at its date and survives a disconnect") {
    expect(run([state(mics: [builtIn], at: 10), state(mics: [builtIn], at: 100), state(at: 3599), state(at: 3600)],
               override: hour(airPods)),
           [.hold, .keep, .keep, .end])
}

test("a timed override holds through a codec flicker before suspending") {
    expect(run([state(mics: [builtIn]), state(mics: [builtIn], at: 0.4), state(at: 0.6),
                state(mics: [builtIn], at: 5), state(mics: [builtIn], at: 6), state(mics: [builtIn], at: 7)],
               override: hour(airPods)),
           [.hold, .hold, .keep, .hold, .keep, .keep])
}

test("a timed override expires even while its mic is missing") {
    expect(run([state(mics: [builtIn], at: 3600)], override: hour(airPods)), [.end])
}

test("a quick override ends when the output stays changed") {
    expect(run([state(output: airPodsOut), state(output: airPodsOut, at: 0.4), state(output: airPodsOut, at: 1.0)],
               override: quick(soundcore, on: soundcoreOut)),
           [.hold, .hold, .end])
}

test("a quick override ends when its mic stays disconnected") {
    expect(run([state(mics: [builtIn]), state(mics: [builtIn], at: 1.0)],
               override: quick(soundcore, on: soundcoreOut)),
           [.hold, .end])
}

test("until-disconnect ends when the mic stays gone, not on an output change") {
    expect(run([state(output: airPodsOut), state(mics: [builtIn], at: 1), state(mics: [builtIn], at: 2)],
               override: untilDisconnect(soundcore)),
           [.keep, .hold, .end])
}

test("a 0.3 s flicker does not end an override, and restarts the clock") {
    expect(run([state(mics: [builtIn]), state(at: 0.3), state(mics: [builtIn], at: 1.0), state(at: 1.3)],
               override: quick(soundcore, on: soundcoreOut)),
           [.hold, .keep, .hold, .keep])
}

test("an ended override never revives") {
    var grace = OverrideGrace()
    var s = state(mics: [builtIn]) { $0.override = quick(soundcore, on: soundcoreOut) }
    expect(grace.evaluate(s), .hold)

    s.now = start + 1
    expect(grace.evaluate(s), .end)

    s = state(at: 2)
    expect(grace.evaluate(s), .keep)
    expect(decide(s), Decision(mic: builtIn, reason: .reserve))
}

test("a replacement override gets a fresh grace period") {
    var grace = OverrideGrace()
    expect(grace.evaluate(state(mics: [builtIn]) { $0.override = untilDisconnect(soundcore) }), .hold)
    expect(grace.evaluate(state(mics: [builtIn], at: 5) { $0.override = untilDisconnect(airPods) }), .hold)
}

// MARK: - FightGuard

test("stands down after five restores in five seconds, announcing once") {
    var fight = FightGuard()
    let verdicts = (0..<7).map { fight.attempt(at: start + Double($0) * 0.5) }

    expect(verdicts, [.restore, .restore, .restore, .restore, .restore, .announceStandDown, .standDown])
    expect(fight.isStandingDown, true)
    expect(fight.attempt(at: start + 60), .standDown)
}

test("spread out restores never stand down") {
    var fight = FightGuard()
    let verdicts = (0..<20).map { fight.attempt(at: start + Double($0) * 1.25) }

    expect(verdicts.allSatisfy { $0 == .restore }, true)
}

test("reset starts over") {
    var fight = FightGuard()
    for _ in 0..<6 { _ = fight.attempt(at: start) }
    fight.reset()

    expect(fight.isStandingDown, false)
    expect(fight.attempt(at: start), .restore)
}

// MARK: - NoticeGate

test("announces only changes, seeding silently") {
    var gate = NoticeGate()
    let onBuiltIn = Decision(mic: builtIn, reason: .reserve)

    expect(gate.shouldAnnounce(onBuiltIn), false)
    expect(gate.shouldAnnounce(onBuiltIn), false)
    expect(gate.shouldAnnounce(Decision(mic: builtIn, reason: .rule(outputName: "Soundcore"))), true)
    expect(gate.shouldAnnounce(Decision(mic: soundcore, reason: .quickSwitch)), true)
    expect(gate.shouldAnnounce(Decision(mic: soundcore, reason: .quickSwitch)), false)
    expect(gate.shouldAnnounce(onBuiltIn), true)
}

test("with nothing chosen only a different mic is announced") {
    var gate = NoticeGate()
    _ = gate.shouldAnnounce(Decision(mic: builtIn, reason: .reserve))

    expect(gate.shouldAnnounce(Decision(mic: builtIn, reason: .nothingAvailable)), false)
    expect(gate.shouldAnnounce(Decision(mic: airPods, reason: .nothingAvailable)), true)
}

test("after a reset the next decision is silent") {
    var gate = NoticeGate()
    _ = gate.shouldAnnounce(Decision(mic: builtIn, reason: .reserve))
    gate.reset()

    expect(gate.shouldAnnounce(Decision(mic: airPods, reason: .quickSwitch)), false)
}

test("a notice is proposed only once the input matches the decision") {
    expect(settledDecision(state(current: airPods)), nil)
    expect(settledDecision(state()), Decision(mic: builtIn, reason: .reserve))
    expect(settledDecision(state { $0.isPaused = true }), nil)
    expect(settledDecision(state(reserve: [], current: airPods)),
           Decision(mic: airPods, reason: .nothingAvailable))
    expect(settledDecision(state(reserve: [], current: nil)), nil)
}

// MARK: - Temporary use

test("a temporary choice replaces any override, unpauses and is remembered") {
    var s = state {
        $0.isPaused = true
        $0.override = untilDisconnect(airPods)
    }
    s.useTemporarily(fifine, .until(start + 3600))

    expect(s.override, Override(kind: .until(start + 3600), mic: ref(fifine), outputUID: soundcoreOut.uid))
    expect(s.isPaused, false)
    expect(s.lastManual, [soundcoreOut.uid: ref(fifine)])
    expect(s.rules, [])

    s.useTemporarily(iPhone, .untilDisconnect)
    expect(decide(s), Decision(mic: iPhone, reason: .untilDisconnect))
}

test("a timed choice is over when the Mac slept past it") {
    var grace = OverrideGrace()
    expect(grace.evaluate(state { $0.override = hour(airPods) }), .keep)
    expect(grace.evaluate(state(at: 36_000) { $0.override = hour(airPods) }), .end)
}

test("a timed choice restored after a restart keeps its end date") {
    let data = try! JSONEncoder().encode(hour(airPods))
    let restored = try! JSONDecoder().decode(Override.self, from: data)

    var early = OverrideGrace()
    expect(early.evaluate(state(at: 1800) { $0.override = restored }), .keep)
    expect(decide(state(at: 1800) { $0.override = restored }).mic, airPods)

    var late = OverrideGrace()
    expect(late.evaluate(state(at: 3601) { $0.override = restored }), .end)
}

// MARK: - Never use

test("never use removes every rule pointing at the mic") {
    var s = state {
        $0.rules = [rule(soundcoreOut, fifine), rule(airPodsOut, fifine), rule(monitor, iPhone)]
    }
    s.setListState(.blocked, for: ref(fifine))

    expect(s.rules, [rule(monitor, iPhone)])

    // Picking it again by hand brings the rule back.
    s.choose(fifine)
    expect(s.rules, [rule(monitor, iPhone), rule(soundcoreOut, fifine)])
    expect(decide(s).mic, fifine)
}

test("other list changes keep the rules") {
    var s = state { $0.rules = [rule(soundcoreOut, fifine)] }
    s.setListState(.reserve, for: ref(fifine))
    s.setListState(.unlisted, for: ref(fifine))

    expect(s.rules, [rule(soundcoreOut, fifine)])
}

// MARK: - Leaving a quick switch with nothing automatic

test("with nothing automatic, going back returns to the previous mic once") {
    var s = state(reserve: [], current: fifine)

    expect(s.quickSwitch(), .switchTo(soundcore))
    let switched = s.override!
    expect(switched.returnTo, ref(fifine))

    s.currentMicUID = soundcore.uid
    expect(s.quickSwitch(), .backTo(fifine))
    expect(s.returnMic(leaving: switched), fifine)

    // Nothing holds it afterwards.
    expect(decide(s), Decision(mic: nil, reason: .nothingAvailable))
}

test("with an automatic mic nothing is remembered to return to") {
    var s = state()
    s.quickSwitch()

    expect(s.override?.returnTo, nil)
    expect(s.returnMic(leaving: s.override!), nil)
}

test("a new end time for a temporary choice is not announced") {
    var gate = NoticeGate()
    _ = gate.shouldAnnounce(Decision(mic: airPods, reason: .temporary(until: start)))

    expect(gate.shouldAnnounce(Decision(mic: airPods, reason: .temporary(until: start + 60))), false)
}

// MARK: - Editing the lists

test("saving a rule replaces by exact output UID only") {
    let namesake = Output(uid: "CC:output", name: "Soundcore", transport: .bluetooth)
    var rules = savingRule(rule(soundcoreOut, builtIn), in: [])
    rules = savingRule(rule(namesake, fifine), in: rules)
    expect(rules, [rule(soundcoreOut, builtIn), rule(namesake, fifine)])

    rules = savingRule(rule(soundcoreOut, iPhone), in: rules)
    expect(rules, [rule(soundcoreOut, iPhone), rule(namesake, fifine)])
}

test("deleting a rule removes every match by UID or name") {
    let namesake = Output(uid: "CC:output", name: "Soundcore", transport: .bluetooth)
    let rules = [rule(soundcoreOut, builtIn), rule(namesake, fifine), rule(airPodsOut, iPhone)]

    expect(removingRules(for: soundcoreOut, from: rules), [rule(airPodsOut, iPhone)])
    expect(state(output: soundcoreOut) { $0.rules = removingRules(for: soundcoreOut, from: rules) }.rule, nil)
}

test("a mic is in the reserve, unlisted or blocked") {
    var lists = MicLists(reserve: [ref(builtIn), ref(fifine)], blocked: [])

    lists.set(.blocked, for: ref(fifine), in: everyMic)
    expect(lists, MicLists(reserve: [ref(builtIn)], blocked: [ref(fifine)]))
    expect(lists.state(of: ref(fifine), in: everyMic), .blocked)

    lists.set(.reserve, for: ref(fifine), in: everyMic)
    expect(lists, MicLists(reserve: [ref(builtIn), ref(fifine)], blocked: []))

    lists.set(.reserve, for: ref(builtIn), in: everyMic)
    expect(lists.reserve, [ref(builtIn), ref(fifine)])

    lists.set(.unlisted, for: ref(builtIn), in: everyMic)
    expect(lists.reserve, [ref(fifine)])
}

test("an entry with an old UID is recognised by name") {
    var lists = MicLists(reserve: [DeviceRef(uid: "old-port", name: fifine.name)], blocked: [])

    expect(lists.state(of: ref(fifine), in: everyMic), .reserve)
    lists.promote(ref(fifine), in: everyMic)
    expect(lists.reserve, [ref(fifine)])
}

test("promote puts a mic first, once") {
    var lists = MicLists(reserve: [ref(builtIn), ref(fifine)], blocked: [])
    lists.promote(ref(fifine), in: everyMic)
    lists.promote(ref(iPhone), in: everyMic)

    expect(lists.reserve, [ref(iPhone), ref(fifine), ref(builtIn)])
}

test("moving follows the table's drop row") {
    var lists = MicLists(reserve: [ref(builtIn), ref(fifine), ref(iPhone)], blocked: [])
    lists.move(from: 0, to: 3)
    expect(lists.reserve, [ref(fifine), ref(iPhone), ref(builtIn)])

    lists.move(from: 2, to: 0)
    expect(lists.reserve, [ref(builtIn), ref(fifine), ref(iPhone)])

    lists.move(from: 9, to: 0)
    expect(lists.reserve.count, 3)
}

test("the table lists the reserve, then the rest, then unplugged blocked mics") {
    let lists = MicLists(reserve: [ref(airPods), ref(builtIn)], blocked: [ref(fifine), ref(soundcore)])
    let rows = micRows(lists, mics: [builtIn, fifine, iPhone])

    expect(rows, [MicRow(ref: ref(airPods), isConnected: false, state: .reserve),
                  MicRow(ref: ref(builtIn), isConnected: true, state: .reserve),
                  MicRow(ref: ref(fifine), isConnected: true, state: .blocked),
                  MicRow(ref: ref(iPhone), isConnected: true, state: .unlisted),
                  MicRow(ref: ref(soundcore), isConnected: false, state: .blocked)])
}

test("the first run reserves the built-in mic") {
    expect(defaultReserve([airPods, builtIn]), [ref(builtIn)])
    expect(defaultReserve([airPods]), [])
}

// MARK: - User actions

test("choosing with a headset saves its rule and unpauses") {
    var s = state {
        $0.isPaused = true
        $0.override = untilDisconnect(airPods)
    }
    s.choose(fifine)

    expect(s.rules, [rule(soundcoreOut, fifine)])
    expect(s.reserve, [ref(builtIn)])
    expect(s.override, nil)
    expect(s.isPaused, false)
    expect(s.lastManual, [soundcoreOut.uid: ref(fifine)])
}

test("choosing on the speakers moves the mic to the top of the reserve") {
    var s = state(output: speakers)
    s.choose(fifine)

    expect(s.rules, [])
    expect(s.reserve, [ref(fifine), ref(builtIn)])
    expect(s.lastManual, [speakers.uid: ref(fifine)])
}

test("choosing a blocked mic on the speakers keeps it blocked") {
    var s = state(output: speakers) { $0.blocked = [ref(fifine)] }
    s.choose(fifine)

    expect(s.blocked, [ref(fifine)])
    expect(s.reserve, [ref(builtIn)])
    expect(decide(s), Decision(mic: fifine, reason: .untilDisconnect))
}

test("quick switch goes to the headset mic and back") {
    var s = state { $0.rules = [rule(soundcoreOut, builtIn)] }

    expect(s.quickSwitch(), .switchTo(soundcore))
    expect(s.override, quick(soundcore, on: soundcoreOut))
    expect(s.lastManual, [soundcoreOut.uid: ref(soundcore)])
    expect(decide(s), Decision(mic: soundcore, reason: .quickSwitch))

    expect(s.quickSwitch(), .backTo(builtIn))
    expect(s.override, nil)
    // Going back is not a manual choice.
    expect(s.lastManual, [soundcoreOut.uid: ref(soundcore)])
    expect(s.quickSwitch(), .switchTo(soundcore))
}

test("a quick switch with nowhere to go changes nothing") {
    var s = state(mics: [builtIn], output: speakers)

    expect(s.quickSwitch(), nil)
    expect(s.override, nil)
}

test("blocking a mic drops the override that uses it") {
    var s = state { $0.override = untilDisconnect(airPods) }
    s.setListState(.blocked, for: ref(airPods))

    expect(s.override, nil)
    expect(s.blocked, [ref(airPods)])
}

test("the wanted mic is missing for the override, the rule or the first reserve") {
    expect(state().isWantedMicMissing, false)
    expect(state(mics: [builtIn]) { $0.override = hour(airPods) }.isWantedMicMissing, true)
    expect(state(mics: [builtIn]) { $0.rules = [rule(soundcoreOut, fifine)] }.isWantedMicMissing, true)
    expect(state(mics: [builtIn], reserve: [fifine, builtIn]).isWantedMicMissing, true)
    expect(state(mics: [builtIn], reserve: []).isWantedMicMissing, false)
}

// MARK: - VolumeGate

let allUIDs = everyMic.map(\.uid)

test("the volume is due at launch and not on rechecks") {
    var gate = VolumeGate()

    expect(gate.settle(on: builtIn.uid, connected: allUIDs), builtIn.uid)
    expect(gate.settle(on: builtIn.uid, connected: allUIDs), nil)
}

test("a gain changed by a call app afterwards is left alone") {
    var gate = VolumeGate()
    _ = gate.settle(on: fifine.uid, connected: allUIDs)

    // Nothing about the mic changes, however often things are re-evaluated.
    for _ in 0..<5 {
        expect(gate.settle(on: fifine.uid, connected: allUIDs), nil)
    }
}

test("each change of mic is a new activation") {
    var gate = VolumeGate()
    _ = gate.settle(on: builtIn.uid, connected: allUIDs)

    expect(gate.settle(on: fifine.uid, connected: allUIDs), fifine.uid)
    expect(gate.settle(on: builtIn.uid, connected: allUIDs), builtIn.uid)
}

// A dispute or a codec flicker that is over before things are quiet never
// reaches the gate, so all it sees is the same mic again.
test("a flicker between settled moments does not reapply") {
    var gate = VolumeGate()
    _ = gate.settle(on: airPods.uid, connected: allUIDs)

    expect(gate.settle(on: airPods.uid, connected: allUIDs), nil)
}

test("a mic missing at a settled moment is due again when it returns") {
    var gate = VolumeGate()
    _ = gate.settle(on: fifine.uid, connected: allUIDs)
    expect(gate.settle(on: nil, connected: [builtIn.uid]), nil)

    expect(gate.settle(on: fifine.uid, connected: allUIDs), fifine.uid)
    expect(gate.settle(on: fifine.uid, connected: allUIDs), nil)
}

test("an unknown current mic changes nothing while the last one is there") {
    var gate = VolumeGate()
    _ = gate.settle(on: builtIn.uid, connected: allUIDs)
    expect(gate.settle(on: nil, connected: allUIDs), nil)

    expect(gate.settle(on: builtIn.uid, connected: allUIDs), nil)
}

// MARK: - Persistence and strings

test("rules and overrides survive encoding") {
    let values = [hour(airPods), quick(soundcore, on: soundcoreOut), untilDisconnect(fifine)]
    let data = try? JSONEncoder().encode(values)
    let decoded = data.flatMap { try? JSONDecoder().decode([Override].self, from: $0) }

    expect(decoded, values)
}

test("notices read as one sentence") {
    expect(L10n.notice("MacBook", .rule(outputName: "Soundcore")), "Mic: MacBook – regra do Soundcore")
    expect(L10n.notice("AirPods", .quickSwitch), "Mic: AirPods – troca rápida")
}

test("Portuguese is the default language and English the alternative") {
    expect(L10n.microphoneWith("Soundcore"), "Microfone com Soundcore")
    L10n.language = .en
    expect(L10n.microphoneWith("Soundcore"), "Microphone with Soundcore")
    L10n.language = .ptBR
}

test("time left is rounded up to whole minutes") {
    expect(L10n.remaining(.until(start + 2461), now: start), "Faltam 42 min")
}

// MARK: - Sound quality

func sound(_ rate: Double, micInUse: Bool = false) -> Sound {
    Sound(sampleRate: rate, isHeadsetMicInUse: micInUse)
}

test("quality levels at their boundaries") {
    expect(SoundQuality(sampleRate: 48000), .full)
    expect(SoundQuality(sampleRate: 44100), .full)
    expect(SoundQuality(sampleRate: 44099), .reduced)
    expect(SoundQuality(sampleRate: 24000), .reduced)
    expect(SoundQuality(sampleRate: 16001), .reduced)
    expect(SoundQuality(sampleRate: 16000), .call)
    expect(SoundQuality(sampleRate: 8000), .call)
    expect(SoundQuality(sampleRate: 0), nil)
    expect(SoundQuality(sampleRate: -1), nil)
}

test("a headset in call mode with its mic unused is stuck") {
    expect(isSoundStuck(state(), sound(24000)), true)
    expect(isSoundStuck(state(), sound(16000)), true)
}

test("music mode is not stuck") {
    expect(isSoundStuck(state(), sound(48000)), false)
}

test("an app using the headset mic explains the low quality") {
    expect(isSoundStuck(state(), sound(24000, micInUse: true)), false)
}

test("the headset mic being the input explains the low quality") {
    expect(isSoundStuck(state(current: soundcore), sound(24000)), false)
}

test("a headset with no mic listed counts as unused") {
    expect(isSoundStuck(state(mics: [builtIn]), sound(24000)), true)
}

test("only a Bluetooth headset can be stuck") {
    expect(isSoundStuck(state(output: speakers), sound(24000)), false)
    expect(isSoundStuck(state(output: fifineOut), sound(16000)), false)
    expect(isSoundStuck(state(output: nil), sound(16000)), false)
    expect(isSoundStuck(state(), sound(0)), false)
}

let uidA = soundcoreOut.uid

test("stuck is believed only after the confirmation, and said once") {
    var gate = StuckGate()
    expect(gate.observe(true, output: uidA, at: start), false)
    expect(gate.confirmAt, start + 5)
    expect(gate.observe(true, output: uidA, at: start + 4.9), false)
    expect(gate.isStuck, false)

    expect(gate.observe(true, output: uidA, at: start + 5), true)
    expect(gate.isStuck, true)
    expect(gate.confirmAt, nil)
    expect(gate.observe(true, output: uidA, at: start + 60), false)
}

test("a condition that clears in time starts over") {
    var gate = StuckGate()
    _ = gate.observe(true, output: uidA, at: start)
    expect(gate.observe(false, output: uidA, at: start + 3), false)
    expect(gate.confirmAt, nil)

    expect(gate.observe(true, output: uidA, at: start + 4), false)
    expect(gate.observe(true, output: uidA, at: start + 8), false)
    expect(gate.observe(true, output: uidA, at: start + 9), true)
}

test("a new episode is announced again") {
    var gate = StuckGate()
    _ = gate.observe(true, output: uidA, at: start)
    _ = gate.observe(true, output: uidA, at: start + 5)
    _ = gate.observe(false, output: uidA, at: start + 10)
    expect(gate.isStuck, false)

    _ = gate.observe(true, output: uidA, at: start + 20)
    expect(gate.observe(true, output: uidA, at: start + 25), true)
}

test("another output starts over") {
    var gate = StuckGate()
    _ = gate.observe(true, output: uidA, at: start)
    _ = gate.observe(true, output: uidA, at: start + 5)

    expect(gate.observe(true, output: airPodsOut.uid, at: start + 6), false)
    expect(gate.isStuck, false)
    expect(gate.observe(true, output: airPodsOut.uid, at: start + 11), true)
}

test("a hushed episode is shown but not said, and the next one is") {
    var gate = StuckGate()
    _ = gate.observe(true, output: uidA, at: start)
    gate.hush()
    expect(gate.observe(true, output: uidA, at: start + 5), false)
    expect(gate.isStuck, true)

    _ = gate.observe(false, output: uidA, at: start + 6)
    _ = gate.observe(true, output: uidA, at: start + 7)
    expect(gate.observe(true, output: uidA, at: start + 12), true)
}

// MARK: - Bluetooth address

test("the address is read from either half of a headset") {
    expect(bluetoothAddress(in: "AA-BB-CC-DD-EE-78:output"), "AA-BB-CC-DD-EE-78")
    expect(bluetoothAddress(in: "aa-bb-cc-dd-ee-78:input"), "aa-bb-cc-dd-ee-78")
    expect(bluetoothAddress(in: "AA-BB-CC-DD-EE-78"), "AA-BB-CC-DD-EE-78")
}

test("anything else is not an address") {
    for uid in ["BuiltInSpeakerDevice", "AA-BB-CC-DD-EE:output", "AA-BB-CC-DD-EE-78-99:output",
                "AA-BB-CC-DD-EE-7G:output", "AA:BB:CC:DD:EE:78", "xAA-BB-CC-DD-EE-78:output",
                "AA-BB-CC-DD-EE-78x", "AA-BB-CC-DD-EE-78\n", ""] {
        expect(bluetoothAddress(in: uid), nil)
    }
}

// MARK: - Sound strings

test("levels and rates are written per language") {
    expect(L10n.soundTitle(.full), "Qualidade: Máxima")
    expect(L10n.kilohertz(48000), "48 kHz")
    expect(L10n.kilohertz(44100), "44,1 kHz")
    expect(L10n.statusSoundValue(.reduced, 24000, isStuck: true), "Reduzida (24 kHz), presa")
    expect(L10n.reconnectedNotice(.full, 48000), "Qualidade: Máxima, 48 kHz")

    L10n.language = .en
    expect(L10n.soundTitle(.call), "Quality: Call")
    expect(L10n.kilohertz(44100), "44.1 kHz")
    L10n.language = .ptBR
}

// MARK: - Trying the mic

test("hearing yourself needs something worn on the ears") {
    expect(canHearYourself(on: airPodsOut), true)
    expect(canHearYourself(on: fifineOut), true)
    // Headphones in the jack are the built-in output too.
    expect(canHearYourself(on: Output(uid: "jack", name: "Fones", transport: .builtIn)), true)
    expect(canHearYourself(on: speakers), false)
    expect(canHearYourself(on: monitor), false)
    expect(canHearYourself(on: nil), false)
}

test("the level fills between silence and full scale") {
    var meter = LevelMeter()
    meter.observe(average: -160, peak: -160, at: start)
    expect(meter.fill, 0)
    meter.observe(average: -27, peak: -160, at: start)
    expect(meter.fill, 0.5)
    meter.observe(average: 3, peak: -160, at: start)
    expect(meter.fill, 1)
}

test("each loudness has its verdict") {
    for (peak, verdict) in [(-60.0, LevelMeter.Verdict.silent), (-30, .low), (-10, .good), (-1, .high)] {
        var meter = LevelMeter()
        meter.observe(average: -60, peak: peak, at: start)
        expect(meter.verdict, verdict)
    }
}

test("a gap in the speech does not change the verdict, a long one does") {
    var meter = LevelMeter()
    meter.observe(average: -20, peak: -10, at: start)
    meter.observe(average: -80, peak: -80, at: start + 1.5)
    expect(meter.verdict, .good)
    meter.observe(average: -80, peak: -80, at: start + 2.5)
    expect(meter.verdict, .silent)
}

// MARK: - Updates

test("only this app's release tags name a version") {
    expect(releaseVersion(inTag: "plus-v1.2.0"), "1.2.0")
    expect(releaseVersion(inTag: "plus-v2"), "2")

    // The first of these are the original MicPin's.
    for tag in ["v1.2.0", "1.2.0", "plus-v", "plus-v1.2.0-beta", "plus-v1..2", "xplus-v1.2", ""] {
        expect(releaseVersion(inTag: tag), nil)
    }
}

test("versions compare number by number") {
    expect(isVersion("1.2.0", newerThan: "1.1.0"), true)
    expect(isVersion("1.10.0", newerThan: "1.9.9"), true)
    expect(isVersion("2.0", newerThan: "1.99.99"), true)
    expect(isVersion("1.2.1", newerThan: "1.2"), true)
    expect(isVersion("1.2", newerThan: "1.2.0"), false)
    expect(isVersion("1.2.0", newerThan: "1.2.0"), false)
    expect(isVersion("1.1.9", newerThan: "1.2.0"), false)
}

test("GitHub's answer becomes an update, or nothing certain") {
    func update(_ json: String, _ current: String) -> Project.Update {
        Project.update(in: Data(json.utf8), current: current)
    }

    expect(update(#"{"tag_name": "plus-v1.3.0", "draft": false}"#, "1.2.0"), .available("1.3.0"))
    expect(update(#"{"tag_name": "plus-v1.2.0"}"#, "1.2.0"), .latest)
    expect(update(#"{"tag_name": "plus-v1.1.0"}"#, "1.2.0"), .latest)
    expect(update(#"{"tag_name": "v9.0.0"}"#, "1.2.0"), .unknown)
    expect(update(#"{"message": "API rate limit exceeded"}"#, "1.2.0"), .unknown)
    expect(update("", "1.2.0"), .unknown)
}

// MARK: - Result

if failures.isEmpty {
    print("\(total) tests passed")
    exit(0)
}

for failure in failures {
    print("FAIL \(failure)")
}

print("\(failures.count) failed expectation(s) in \(total) tests")
exit(1)
