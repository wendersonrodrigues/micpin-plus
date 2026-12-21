import AppKit
import ServiceManagement

L10n.language = Prefs.language

if CommandLine.arguments.contains("--status") {
    let devices = Audio.inputDevices()
    let currentID = Audio.defaultInputID
    let current = devices.first { $0.id == currentID }?.name ?? L10n.unknown

    let pinned = Prefs.pinnedUID.flatMap { uid in devices.first { $0.uid == uid } }
        ?? Prefs.pinnedName.flatMap { name in devices.first { $0.name == name } }
    let isHolding = !Prefs.isPaused && pinned != nil && currentID == pinned?.id
    let isRunning = !NSRunningApplication.runningApplications(
        withBundleIdentifier: "io.github.wendersonrodrigues.micpinplus").isEmpty

    let rows = [
        (L10n.statusPinned, Prefs.pinnedName ?? L10n.nothing),
        (L10n.statusConnected, L10n.yesNo(pinned != nil)),
        (L10n.statusPaused, L10n.yesNo(Prefs.isPaused)),
        (L10n.statusDefaultInput, current),
        (L10n.statusHolding, L10n.yesNo(isHolding)),
        (L10n.statusRunning, L10n.yesNo(isRunning)),
    ]

    for (label, value) in rows {
        print("\(label):".padding(toLength: 17, withPad: " ", startingAt: 0) + value)
    }

    print("\(L10n.statusInputs):")

    for device in devices {
        print("  \(device.id == currentID ? "*" : " ") \(device.name)")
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

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
