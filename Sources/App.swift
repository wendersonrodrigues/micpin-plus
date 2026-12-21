import AppKit
import CoreAudio
import ServiceManagement

// MicPin+ — keeps a chosen audio input as the macOS default.
// Forked from MicPin by Swapnil Bhavsar (MIT).
//
// macOS has no device-priority preference: whatever was plugged in or paired
// most recently becomes the default input, so connecting a headset silently
// hands the microphone over to it. MicPin+ listens for CoreAudio default-device
// and device-list changes and puts the pinned device back.
//
// Output selection is never touched.

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "MicPin+")
        statusItem.button?.image?.isTemplate = true

        menu.delegate = self
        statusItem.menu = menu

        Audio.addSystemListener(kAudioHardwarePropertyDefaultInputDevice) { [weak self] in
            self?.enforce()
        }

        Audio.addSystemListener(kAudioHardwarePropertyDevices) { [weak self] in
            self?.enforceRepeatedly()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        enforceRepeatedly()
        refreshIcon()

    }

    @objc private func handleWake() {
        enforceRepeatedly()
    }

    // MARK: Enforcement

    // The pinned mic is the whole reserve list for now: no rules, no blocked
    // mics and no overrides, so the decision is simply "hold the pinned one".
    private func currentState(_ devices: [AudioDevice]) -> State {
        var reserve: [DeviceRef] = []

        if Prefs.pinnedUID != nil || Prefs.pinnedName != nil {
            reserve = [DeviceRef(uid: Prefs.pinnedUID ?? "", name: Prefs.pinnedName ?? "")]
        }

        return State(isPaused: Prefs.isPaused,
                     mics: devices.map(\.mic),
                     output: Audio.defaultOutput(),
                     reserve: reserve,
                     currentMicUID: devices.first { $0.id == Audio.defaultInputID }?.uid,
                     now: Date())
    }

    // Ignores the pause switch: the menu and icon still show the pinned mic.
    private var pinnedDevice: AudioDevice? {
        let devices = Audio.inputDevices()
        let uid = automatic(currentState(devices)).mic?.uid

        return devices.first { $0.uid == uid }
    }

    private func enforce() {
        defer { refreshIcon() }

        let devices = Audio.inputDevices()
        let decision = decide(currentState(devices))

        guard let target = devices.first(where: { $0.uid == decision.mic?.uid }) else {
            return
        }

        let current = Audio.defaultInputID

        guard current != target.id else {
            return
        }

        let previousName = devices.first { $0.id == current }?.name ?? "unknown device"

        guard Audio.setDefaultInput(target.id) else {
            NSLog("MicPinPlus: failed to set default input to \(target.name)")
            return
        }

        NSLog("MicPinPlus: input was \"\(previousName)\", restored \"\(target.name)\"")
    }

    // macOS sometimes assigns the default input a beat after the device-list
    // notification fires, overwriting whatever we just set. Re-check briefly.
    private func enforceRepeatedly() {
        enforce()

        for delay in [0.4, 1.0, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.enforce()
            }
        }
    }

    private func refreshIcon() {
        let symbol: String

        if Prefs.isPaused {
            symbol = "mic.slash.fill"
        } else if Prefs.pinnedUID == nil && Prefs.pinnedName == nil {
            symbol = "mic"
        } else if pinnedDevice == nil {
            symbol = "mic.badge.xmark.fill"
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
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let devices = Audio.inputDevices()
        let target = pinnedDevice

        // Widest row decides the menu width, so every custom view agrees.
        let labels = [statusLine(), L10n.inputDevice, L10n.openAtLogin, L10n.soundSettings, L10n.quit]
        let widest = (labels + devices.map(\.name)).reduce(CGFloat(210)) {
            max($0, Style.width(for: $1, extra: 46))
        }

        // One switch for the whole app, on the status row. "Pin nothing" and
        // "Pause pinning" used to sit at the bottom doing near-identical
        // things — both stopped the mic being held, differing only in whether
        // the choice was remembered, which is a distinction nobody wants to
        // think about.
        menu.addItem(toggleRow({ [weak self] in self?.statusLine() ?? "" },
                               isOn: !Prefs.isPaused, width: widest,
                               emphasised: true) { [weak self] isOn in
            Prefs.isPaused = !isOn
            self?.enforce()
            return isOn
        })

        menu.addItem(.separator())
        menu.addItem(sectionHeader(L10n.inputDevice, width: widest))

        for device in devices {
            menu.addItem(deviceRow(device, isPinned: device.uid == target?.uid, isAvailable: true,
                                   width: widest))
        }

        if devices.isEmpty {
            menu.addItem(sectionHeader(L10n.noInputDevices, width: widest))
        }

        // An unplugged choice still gets a row, so it is visible rather than
        // silently missing from the list.
        if target == nil, let name = Prefs.pinnedName {
            let absent = AudioDevice(id: 0, uid: Prefs.pinnedUID ?? name,
                                     name: L10n.notConnected(name), transport: 0)
            menu.addItem(deviceRow(absent, isPinned: true, isAvailable: false, width: widest))
        }

        menu.addItem(.separator())
        menu.addItem(toggleRow({ L10n.openAtLogin },
                               isOn: SMAppService.mainApp.status == .enabled,
                               width: widest) { [weak self] isOn in
            self?.setLoginItem(enabled: isOn) ?? false
        })
        menu.addItem(actionRow(L10n.soundSettings, action: #selector(openSoundSettings), width: widest))

        menu.addItem(.separator())
        menu.addItem(actionRow(L10n.quit, action: #selector(quit), width: widest,
                               keyEquivalent: "q", shortcut: "⌘Q"))
    }

    private func statusLine() -> String {
        if Prefs.isPaused {
            return L10n.appOff
        }

        guard Prefs.pinnedUID != nil || Prefs.pinnedName != nil else {
            return L10n.chooseMicrophone
        }

        guard let target = pinnedDevice else {
            return L10n.unplugged(Prefs.pinnedName ?? L10n.yourMicrophone)
        }

        return L10n.holding(target.name)
    }

    private func sectionHeader(_ title: String, width: CGFloat) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.view = SectionHeaderView(title: title, width: width)

        return item
    }

    private func deviceRow(_ device: AudioDevice, isPinned: Bool, isAvailable: Bool,
                           width: CGFloat) -> NSMenuItem {
        let item = NSMenuItem(title: device.name, action: #selector(pinDevice(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = device.uid
        item.isEnabled = isAvailable
        item.view = DeviceRowView(device: device, isPinned: isPinned, isAvailable: isAvailable,
                                  width: width)

        return item
    }

    private func actionRow(_ title: String, action: Selector, width: CGFloat,
                           keyEquivalent: String = "", shortcut: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.view = ActionRowView(title: title, shortcut: shortcut, width: width)

        return item
    }

    private func toggleRow(_ title: @escaping () -> String, isOn: Bool, width: CGFloat,
                           emphasised: Bool = false,
                           onToggle: @escaping (Bool) -> Bool) -> NSMenuItem {
        // The action exists for Return and Space; a mouse click is handled by
        // the view itself and never routed here, so it cannot double-fire.
        let item = NSMenuItem(title: title(), action: #selector(activateToggle(_:)), keyEquivalent: "")
        item.target = self
        item.view = ToggleRowView(title: title, isOn: isOn, width: width,
                                  emphasised: emphasised, onToggle: onToggle)

        return item
    }

    @objc private func activateToggle(_ sender: NSMenuItem) {
        (sender.view as? ToggleRowView)?.activate()
    }

    // MARK: Actions

    @objc private func pinDevice(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else {
            return
        }

        Prefs.pinnedUID = uid
        Prefs.pinnedName = Audio.inputDevices().first { $0.uid == uid }?.name
        Prefs.isPaused = false
        enforce()
    }

    @objc private func togglePause() {
        Prefs.isPaused.toggle()
        enforce()
    }

    /// Returns the state that actually took effect, so the switch can revert.
    private func setLoginItem(enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }

            return enabled
        } catch {
            NSLog("MicPinPlus: login item toggle failed: \(error.localizedDescription)")

            // The menu is still open; an alert cannot be shown over menu
            // tracking, so dismiss first and report afterwards.
            menu.cancelTracking()

            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = L10n.loginItemFailed
                alert.informativeText = error.localizedDescription
                alert.alertStyle = .warning
                alert.runModal()
            }

            return !enabled
        }
    }

    @objc private func openSoundSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") else {
            return
        }

        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
