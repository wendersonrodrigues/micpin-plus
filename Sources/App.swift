import AppKit
import CoreAudio

// MicPin+ — keeps a chosen audio input as the macOS default.
// Forked from MicPin by Swapnil Bhavsar (MIT).
//
// macOS has no device-priority preference: whatever was plugged in or paired
// most recently becomes the default input, so connecting a headset silently
// hands the microphone over to it. MicPin+ listens for CoreAudio default-device
// and device-list changes and puts back the mic chosen for the headset in use.
//
// Output selection is never touched.

enum BundleID {
    static let app = "io.github.wendersonrodrigues.micpinplus"
    static let original = "com.chitranu.micpin"

    static func running(_ id: String) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: id)
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var settings: SettingsController?

    private var grace = OverrideGrace()
    private var fight = FightGuard()
    private var rechecks: [DispatchWorkItem] = []
    private var settle: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        // A quick switch belongs to the moment it was made in.
        if Prefs.override?.kind == .quick {
            Prefs.override = nil
        }

        if Prefs.reserve == nil {
            let reserve = defaultReserve(Audio.inputDevices().map(\.mic))

            if !reserve.isEmpty {
                Prefs.reserve = reserve
            }
        }

        // Our own change comes back through here, finds the input already
        // right and stops.
        Audio.addSystemListener(kAudioHardwarePropertyDefaultInputDevice) { [weak self] in
            self?.evaluate()
        }

        Audio.addSystemListener(kAudioHardwarePropertyDevices) { [weak self] in
            self?.hardwareChanged()
        }

        Audio.addSystemListener(kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            self?.hardwareChanged()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        hardwareChanged()
    }

    @objc private func handleWake() {
        hardwareChanged()
    }

    // MARK: Enforcement

    // macOS sometimes assigns the default input a beat after the notification
    // fires, overwriting whatever we just set. Re-check briefly. Each check
    // decides afresh, and a newer event replaces the pending ones.
    private func hardwareChanged() {
        fight.reset()
        rechecks.forEach { $0.cancel() }
        evaluate()

        rechecks = [0.4, 1.0, 2.5].map { delay in
            let work = DispatchWorkItem { [weak self] in self?.evaluate() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)

            return work
        }

        settings?.reload()
    }

    private func evaluate() {
        let devices = Audio.inputDevices()
        var state = State.current(devices)

        switch grace.evaluate(state) {
        case .keep:
            break
        case .hold:
            // Possibly just a headset changing codec: change nothing yet.
            lookAgainSoon()
            refreshIcon(state)
            return
        case .end:
            Prefs.override = nil
            state.override = nil
        }

        refreshIcon(state)

        let decision = decide(state)

        guard let target = devices.first(where: { $0.uid == decision.mic?.uid }),
              target.uid != state.currentMic?.uid else {
            return
        }

        switch fight.attempt(at: state.now) {
        case .restore:
            break
        case .announceStandDown:
            NSLog("MicPinPlus: something keeps taking the input back; standing down until something changes")
            return
        case .standDown:
            return
        }

        let previousName = state.currentMic?.name ?? "unknown device"

        guard Audio.setDefaultInput(target.id) else {
            NSLog("MicPinPlus: failed to set default input to \(target.name)")
            return
        }

        NSLog("MicPinPlus: input was \"\(previousName)\", set \"\(target.name)\" (\(decision.reason.key))")
    }

    private func lookAgainSoon() {
        settle?.cancel()

        let work = DispatchWorkItem { [weak self] in self?.evaluate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
        settle = work
    }

    /// Every change the user makes goes through here.
    private func apply(_ state: State) {
        Prefs.save(state)
        fight.reset()
        evaluate()
        settings?.reload()
    }

    private func change(_ edit: (inout State) -> Void) {
        var state = State.current(Audio.inputDevices())
        edit(&state)
        apply(state)
    }

    private func refreshIcon(_ state: State) {
        let symbol: String

        if state.isPaused {
            symbol = "mic.slash.fill"
        } else if state.isWantedMicMissing {
            symbol = "mic.badge.xmark.fill"
        } else if decide(state).mic == nil {
            symbol = "mic"
        } else {
            symbol = "mic.fill"
        }

        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MicPin+")
            ?? NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "MicPin+")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let devices = Audio.inputDevices()
        let model = MenuModel(state: State.current(devices), devices: devices,
                              isOriginalRunning: !BundleID.running(BundleID.original).isEmpty)

        menuItems(model, menuActions()).forEach(menu.addItem)
    }

    private func menuActions() -> MenuActions {
        MenuActions(
            choose: { [weak self] mic in
                self?.change { $0.choose(mic) }
            },
            setListState: { [weak self] listState, mic in
                self?.change { $0.setListState(listState, for: DeviceRef(mic)) }
            },
            deleteRule: { [weak self] output in
                self?.change { $0.rules = removingRules(for: output, from: $0.rules) }
            },
            quitOriginal: {
                BundleID.running(BundleID.original).forEach { $0.terminate() }
            },
            setEnabled: { [weak self] isOn in
                self?.change { $0.isPaused = !isOn }
            },
            openSettings: { [weak self] in
                self?.openSettings()
            },
            openSoundSettings: {
                guard let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") else {
                    return
                }

                NSWorkspace.shared.open(url)
            },
            quit: {
                NSApp.terminate(nil)
            }
        )
    }

    private func openSettings() {
        if settings == nil {
            settings = SettingsController(SettingsActions(
                state: { State.current(Audio.inputDevices()) },
                apply: { [weak self] in self?.apply($0) }
            ))
        }

        settings?.show()
    }
}
