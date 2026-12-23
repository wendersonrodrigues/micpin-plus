import AppKit
import CoreAudio
import ServiceManagement

L10n.language = Prefs.language

/// Prints "label: value" lines with the values in one column.
private func printRows(_ rows: [(String, String)], indent: String = "") {
    let width = rows.map { $0.0.count }.max() ?? 0

    for (label, value) in rows {
        print(indent + "\(label):".padding(toLength: width + 2, withPad: " ", startingAt: 0) + value)
    }
}

private func transportName(_ transport: UInt32) -> String {
    switch transport {
    case kAudioDeviceTransportTypeBuiltIn: return L10n.transportBuiltIn
    case kAudioDeviceTransportTypeBluetooth: return "Bluetooth"
    case kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth LE"
    case kAudioDeviceTransportTypeUSB: return "USB"
    case kAudioDeviceTransportTypeContinuityCaptureWired,
         kAudioDeviceTransportTypeContinuityCaptureWireless:
        return L10n.transportContinuity
    case kAudioDeviceTransportTypeVirtual: return L10n.transportVirtual
    case kAudioDeviceTransportTypeAggregate: return L10n.transportAggregate
    case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
    case kAudioDeviceTransportTypeHDMI: return "HDMI"
    case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
    case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
    case kAudioDeviceTransportTypePCI: return "PCI"
    default: return L10n.transportOther
    }
}

// The reconnect's helper, see HeadsetLink.
if let flag = CommandLine.arguments.firstIndex(of: HeadsetLink.dropArgument) {
    let address = CommandLine.arguments.dropFirst(flag + 1).first
    exit(address.map(HeadsetLink.dropLink) == true ? 0 : 1)
}

// Read only, like --status.
if CommandLine.arguments.contains("--devices") {
    let mics = Audio.inputDevices().map(\.mic)
    let inputID = Audio.defaultInputID
    let outputID = Audio.defaultOutputID

    for device in Audio.reports() {
        var marks: [String] = []
        if device.id == inputID { marks.append(L10n.defaultInput) }
        if device.id == outputID { marks.append(L10n.defaultOutput) }

        print(device.name + (marks.isEmpty ? "" : " [\(marks.joined(separator: ", "))]"))

        var rows = [
            ("UID", device.uid),
            (L10n.devicesTransport, transportName(device.transport)),
            (L10n.devicesChannels, L10n.channels(input: device.inputChannels, output: device.outputChannels)),
            (L10n.devicesSampleRate, device.sampleRate.map { "\(Int($0)) Hz" } ?? L10n.unknown),
        ]

        if device.inputChannels > 0 {
            var volume = L10n.volumeNotAdjustable

            if let value = device.volume {
                volume = L10n.volume(onMainControl: device.volumeElements == [kAudioObjectPropertyElementMain],
                                     percent: Int((value * 100).rounded()))
            }

            rows.append((L10n.devicesVolume, volume))
        }

        if device.outputChannels > 0, let output = Audio.output(device.id) {
            rows.append((L10n.devicesPairedMic, pairedMic(for: output, in: mics)?.name ?? L10n.none))
        }

        printRows(rows, indent: "  ")
    }

    exit(0)
}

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

    var rule = L10n.none

    // A rule can exist without deciding: its mic unplugged, or an override.
    if let match = state.rule {
        rule = "\(match.output.name) → \(match.mic.name)"

        if decision.reason != .rule(outputName: state.output?.name ?? "") {
            rule += " (\(L10n.statusNotInEffect))"
        }
    }

    var sound = L10n.none

    if let now = Audio.sound(of: state.output, among: devices), let quality = now.quality {
        sound = L10n.statusSoundValue(quality, now.sampleRate, isStuck: isSoundStuck(state, now))
    }

    let rows = [
        (L10n.statusOutput, state.output?.name ?? L10n.unknown),
        (L10n.statusSound, sound),
        (L10n.statusInput, state.currentMic?.name ?? L10n.unknown),
        (L10n.statusRule, rule),
        (L10n.statusReason, L10n.reason(decision.reason)),
        (L10n.statusOverride, active),
        (L10n.statusReserve, names(state.reserve)),
        (L10n.statusBlocked, names(state.blocked)),
        (L10n.statusPaused, L10n.yesNo(state.isPaused)),
        (L10n.statusRunning, L10n.yesNo(!BundleID.running(BundleID.app).isEmpty)),
    ]

    printRows(rows)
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
