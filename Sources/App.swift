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
    private var hotKeys: HotKeyCenter?
    private var isShortcutTaken = false

    private var grace = OverrideGrace()
    private var fight = FightGuard()
    private var rechecks: [DispatchWorkItem] = []
    private var settle: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        menu.delegate = self
        menu.autoenablesItems = false

        // The menu is attached only while it is open: with one set, a status
        // item never reports which button was clicked.
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        hotKeys = HotKeyCenter { [weak self] in self?.quickSwitch() }
        registerShortcut()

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

    // MARK: Status item

    @objc private func statusClicked() {
        // Keyboard and VoiceOver activation arrive without a mouse event and
        // get the menu.
        if let event = NSApp.currentEvent,
           event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            quickSwitch()
            return
        }

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        DispatchQueue.main.async { [weak self] in self?.statusItem.menu = nil }
    }

    // MARK: Quick switch

    private func quickSwitch() {
        var state = State.current(Audio.inputDevices())

        guard state.quickSwitch() != nil else {
            NSLog("MicPinPlus: no other microphone to switch to")
            return
        }

        apply(state)
    }

    @discardableResult
    private func registerShortcut() -> Bool {
        isShortcutTaken = hotKeys?.register(Prefs.hotKey) == false

        return !isShortcutTaken
    }

    /// Keeps the previous shortcut when the new one is not available.
    private func setShortcut(_ hotKey: HotKey?) -> Bool {
        guard hotKeys?.register(hotKey) == true else {
            registerShortcut()
            return false
        }

        Prefs.hotKey = hotKey
        isShortcutTaken = false

        return true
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
        statusItem.button?.image = statusImage(state)
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let devices = Audio.inputDevices()
        let model = MenuModel(state: State.current(devices), devices: devices,
                              isOriginalRunning: !BundleID.running(BundleID.original).isEmpty,
                              shortcut: isShortcutTaken ? nil : Prefs.hotKey?.display)

        menuItems(model, menuActions()).forEach(menu.addItem)
    }

    // NSMenu moves the keyboard highlight without redrawing custom views.
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        menu.items.forEach { $0.view?.needsDisplay = true }
    }

    private func menuActions() -> MenuActions {
        MenuActions(
            quickSwitch: { [weak self] in
                self?.quickSwitch()
            },
            returnToAutomatic: { [weak self] in
                self?.change { $0.override = nil }
            },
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
                apply: { [weak self] in self?.apply($0) },
                isShortcutTaken: { [weak self] in self?.isShortcutTaken ?? false },
                setShortcut: { [weak self] in self?.setShortcut($0) ?? false },
                // While recording, the shortcut has to reach the window.
                setRecording: { [weak self] recording in
                    if recording {
                        self?.hotKeys?.unregister()
                    } else {
                        self?.registerShortcut()
                    }
                }
            ))
        }

        settings?.show()
    }
}
