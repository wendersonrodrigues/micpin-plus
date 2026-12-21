import AppKit
import ServiceManagement

L10n.language = Prefs.language

if CommandLine.arguments.contains("--status") {
    let devices = Audio.inputDevices()
    let state = State.current(devices)
    let decision = decide(state)

    func names(_ refs: [DeviceRef]) -> String {
        refs.isEmpty ? L10n.none : refs.map(\.name).joined(separator: ", ")
    }

    var active = L10n.none

    if let override = state.override {
        active = "\(override.mic.name) (\(L10n.remaining(override.kind, now: state.now)))"
    }

    let rows = [
        (L10n.statusOutput, state.output?.name ?? L10n.unknown),
        (L10n.statusInput, state.currentMic?.name ?? L10n.unknown),
        (L10n.statusRule, state.rule.map { "\($0.output.name) → \($0.mic.name)" } ?? L10n.none),
        (L10n.statusReason, L10n.reason(decision.reason)),
        (L10n.statusOverride, active),
        (L10n.statusReserve, names(state.reserve)),
        (L10n.statusBlocked, names(state.blocked)),
        (L10n.statusPaused, L10n.yesNo(state.isPaused)),
        (L10n.statusRunning, L10n.yesNo(!BundleID.running(BundleID.app).isEmpty)),
    ]

    for (label, value) in rows {
        print("\(label):".padding(toLength: 17, withPad: " ", startingAt: 0) + value)
    }

    print("\(L10n.statusInputs):")

    for device in devices {
        print("  \(device.uid == state.currentMicUID ? "*" : " ") \(device.name)")
    }

    exit(0)
}

// Lets the login item be scripted from a terminal instead of only via the menu.
if CommandLine.arguments.contains("--register-login-item") {
    do {
        try SMAppService.mainApp.register()
        print("login item status: \(SMAppService.mainApp.status.rawValue) (1 = enabled)")
        exit(0)
    } catch {
        print("login item registration failed: \(error.localizedDescription)")
        exit(1)
    }
}

if CommandLine.arguments.contains("--unregister-login-item") {
    do {
        try SMAppService.mainApp.unregister()
        print("login item status: \(SMAppService.mainApp.status.rawValue) (0 = not registered)")
        exit(0)
    } catch {
        print("login item removal failed: \(error.localizedDescription)")
        exit(1)
    }
}

// A second copy would only fight the first over the input.
if BundleID.running(BundleID.app).contains(where: { $0.processIdentifier != getpid() }) {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
