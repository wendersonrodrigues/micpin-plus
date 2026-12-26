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
    private var expiry: DispatchSourceTimer?

    private let notice = Notice()
    private var gate = NoticeGate()
    private var volumeGate = VolumeGate()
    private var pendingSettled: DispatchWorkItem?
    private var wasPaused: Bool?

    private var stuck = StuckGate()
    private var stuckCheck: DispatchWorkItem?
    private var soundListeners: [DeviceListener] = []
    private let link = HeadsetLink()
    private var soundReport: DispatchWorkItem?

    private var isMenuOpen = false
    private var shownInMenu: [String] = []
    private var turn: Turn?
    private var test: MicTest?
    private var levels = LevelFeed()
    private var startsTestOnOpen = false

    private var openness: CGFloat = 1
    private var wantedOpenness: CGFloat = 1
    private var waveTimer: Timer?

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

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(applicationLaunched(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )

        hardwareChanged()

        if !BundleID.running(BundleID.original).isEmpty {
            // The status item has no position to hang the notice from yet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.announce(L10n.originalRunningNotice)
            }
        }
    }

    @objc private func applicationLaunched(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication

        if app?.bundleIdentifier == BundleID.original {
            announce(L10n.originalRunningNotice)
        }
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
        isMenuOpen = false
        turn = nil
        stopTest()
        DispatchQueue.main.async { [weak self] in self?.statusItem.menu = nil }
    }

    // MARK: Quick switch

    private func quickSwitch() {
        var state = State.current(Audio.inputDevices())

        guard state.quickSwitch() != nil else {
            // Answering a key press, so shown even with notices off.
            notice.show(state.isPaused ? L10n.reason(.paused) : L10n.noOtherMic, below: statusItem.button)
            return
        }

        if isMenuOpen, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            turn = Turn(start: Date(), isBack: state.override == nil)
        }

        apply(state)
        refreshMenu()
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
        link.devicesChanged()
        watchSound()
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

        // Pausing and resuming are the user's own doing, not news.
        if state.isPaused != wasPaused {
            wasPaused = state.isPaused
            gate.reset()
        }

        switch grace.evaluate(state) {
        case .keep:
            break
        case .hold:
            // Possibly just a headset changing codec: change nothing yet.
            lookAgainSoon()
            pendingSettled?.cancel()
            refreshSound(state, devices)
            return
        case .end:
            let ended = state.override
            Prefs.override = nil
            state.override = nil

            if let ended, let mic = state.returnMic(leaving: ended) {
                select(mic, among: devices)
                state.currentMicUID = mic.uid
            }
        }

        armExpiry()
        refreshSound(state, devices)
        whenSettled()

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
            announce(L10n.standDownNotice)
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

    /// A one-off selection, outside what evaluate() holds.
    private func select(_ mic: Mic, among devices: [AudioDevice]) {
        guard let device = devices.first(where: { $0.uid == mic.uid }),
              Audio.setDefaultInput(device.id) else {
            return
        }

        NSLog("MicPinPlus: returned to \"\(device.name)\" after a quick switch")
    }

    // Wall-clock, so that time asleep counts towards the hour.
    private func armExpiry() {
        expiry?.cancel()
        expiry = nil

        guard case .until(let end)? = Prefs.override?.kind else {
            return
        }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: .now() + max(0, end.timeIntervalSinceNow))
        timer.setEventHandler { [weak self] in self?.evaluate() }
        timer.resume()
        expiry = timer
    }

    // MARK: Sound quality

    // Separate from hardwareChanged(): these say nothing about the input, so
    // they neither enforce it nor give FightGuard another chance.
    private func watchSound() {
        soundListeners = []

        let outputID = Audio.defaultOutputID
        let micID = Audio.output(outputID)
            .flatMap { Audio.headsetMic(of: $0, among: Audio.inputDevices()) }?.id
        let watched: [(AudioDeviceID?, AudioObjectPropertySelector)] = [
            (outputID, kAudioDevicePropertyNominalSampleRate),
            (micID, kAudioDevicePropertyNominalSampleRate),
            (micID, kAudioDevicePropertyDeviceIsRunningSomewhere),
        ]

        soundListeners = watched.compactMap { id, selector in
            id.flatMap { DeviceListener($0, selector) { [weak self] in self?.soundChanged() } }
        }
    }

    private func soundChanged() {
        let devices = Audio.inputDevices()
        refreshSound(State.current(devices), devices)
    }

    private func refreshSound(_ state: State, _ devices: [AudioDevice]) {
        let sound = Audio.sound(of: state.output, among: devices)
        showIcon(state, sound)
        watchStuck(state, sound)
        followTest(state)
        refreshMenu()
    }

    // The wave opens and closes instead of jumping, except at launch.
    private func showIcon(_ state: State, _ sound: Sound?) {
        let wanted = statusOpenness(state, sound: sound, showsQuality: Prefs.showsQualityInMenuBar)
        let isFirst = statusItem.button?.image == nil

        if isFirst || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            openness = wanted
        }

        wantedOpenness = wanted
        drawIcon(state)
        statusItem.button?.setAccessibilityLabel(statusLabel(state, sound: sound))

        guard openness != wanted, waveTimer == nil else {
            return
        }

        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }

            self.openness += (self.wantedOpenness - self.openness) * 0.3

            if abs(self.wantedOpenness - self.openness) < 0.02 {
                self.openness = self.wantedOpenness
                timer.invalidate()
                self.waveTimer = nil
            }

            self.drawIcon(State.current(Audio.inputDevices()))
        }
        RunLoop.main.add(timer, forMode: .common)
        waveTimer = timer
    }

    private func drawIcon(_ state: State) {
        statusItem.button?.image = statusImage(state, openness: openness)
    }

    private func watchStuck(_ state: State, _ sound: Sound?) {
        let isSeen = sound.map { isSoundStuck(state, $0) } ?? false

        // Its own preference: not one of the "which mic" notices.
        if stuck.observe(isSeen, output: state.output?.uid, at: state.now),
           Prefs.warnsWhenStuck, !state.isPaused, let name = state.output?.name {
            notice.show(L10n.stuckNotice(name), below: statusItem.button, for: Notice.long)
        }

        stuckCheck?.cancel()
        stuckCheck = nil

        if let due = stuck.confirmAt {
            let work = DispatchWorkItem { [weak self] in self?.soundChanged() }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, due.timeIntervalSinceNow) + 0.1,
                                          execute: work)
            stuckCheck = work
        }
    }

    // MARK: Reconnect

    private var isReconnecting: Bool {
        link.isBusy || soundReport != nil
    }

    private func reconnectHeadset() {
        guard Prefs.reconnects, !isReconnecting,
              let output = Audio.defaultOutput(), output.isBluetoothHeadset else {
            return
        }

        guard !HeadsetLink.isDenied else {
            tellResult(L10n.bluetoothDeniedNotice)
            return
        }

        // The question was left open. Answer it first, then click again.
        guard HeadsetLink.isAllowed else {
            link.requestPermission()
            return
        }

        link.reconnect(outputUID: output.uid) { [weak self] succeeded in
            if succeeded {
                self?.reportSound(of: output.uid, triesLeft: 3)
            } else {
                self?.tellResult(L10n.reconnectFailedNotice)
            }
        }
    }

    // macOS needs a few seconds to return to the headset and settle its rate,
    // and only then is there a truth to tell. A few one-shot looks, then give up.
    private func reportSound(of uid: String, triesLeft: Int) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }

            self.soundReport = nil

            let devices = Audio.inputDevices()
            let output = Audio.defaultOutput()

            if output?.uid == uid, let sound = Audio.sound(of: output, among: devices),
               let quality = sound.quality {
                self.refreshSound(State.current(devices), devices)

                if quality == .full {
                    self.tellResult(L10n.reconnectedNotice(quality, sound.sampleRate))
                } else {
                    self.stuck.hush()
                    self.tellResult(L10n.stillReducedNotice)
                }
            } else if triesLeft > 1 {
                self.reportSound(of: uid, triesLeft: triesLeft - 1)
            } else {
                self.tellResult(L10n.reconnectFailedNotice)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
        soundReport = work
    }

    /// Answering a click, so shown even with notices off.
    private func tellResult(_ text: String) {
        notice.show(text, below: statusItem.button, for: Notice.long)
    }

    // MARK: Trying the mic

    private func toggleTest() {
        guard test == nil else {
            stopTest()
            refreshMenu()
            return
        }

        if MicTest.isAllowed {
            startTest()
            return
        }

        // Neither the question nor the answer can be read under an open menu.
        menu.cancelTracking()

        guard MicTest.isUndecided else {
            tellResult(L10n.microphoneDeniedNotice)
            return
        }

        MicTest.requestPermission { [weak self] isAllowed in
            guard isAllowed else {
                self?.tellResult(L10n.microphoneDeniedNotice)
                return
            }

            // Back to where the click was, now with the test on.
            afterThisEvent {
                self?.startsTestOnOpen = true
                self?.statusItem.menu = self?.menu
                self?.statusItem.button?.performClick(nil)
            }
        }
    }

    private func startTest() {
        let state = State.current(Audio.inputDevices())

        guard let mic = state.currentMic, let output = state.output, canHearYourself(on: output) else {
            return
        }

        levels = LevelFeed()
        test = MicTest(micUID: mic.uid, outputUID: output.uid, feed: levels) { [weak self] in
            self?.testFailed()
        }

        if test == nil {
            testFailed()
        } else {
            refreshMenu()
        }
    }

    private func stopTest() {
        test?.stop()
        test = nil
    }

    private func testFailed() {
        stopTest()
        menu.cancelTracking()
        tellResult(L10n.tryFailedNotice)
    }

    /// Another mic is tried in its turn; another output ends the test, since it
    /// could be a loudspeaker.
    private func followTest(_ state: State) {
        guard let running = test else {
            return
        }

        if state.output?.uid != running.outputUID {
            stopTest()
        } else if let mic = state.currentMic, mic.uid != running.micUID {
            stopTest()
            startTest()
        }
    }

    // MARK: Once settled

    // Waits for things to be quiet and looks again, so a change that is undone
    // or redone on the way counts once or not at all.
    private func whenSettled() {
        pendingSettled?.cancel()

        let work = DispatchWorkItem { [weak self] in
            let devices = Audio.inputDevices()
            let state = State.current(devices)

            self?.applyVolume(state, devices: devices)
            self?.announceChange(state)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        pendingSettled = work
    }

    private func applyVolume(_ state: State, devices: [AudioDevice]) {
        guard !state.isPaused,
              let uid = volumeGate.settle(on: state.currentMic?.uid, connected: devices.map(\.uid)),
              let volume = Prefs.volumes[uid],
              let device = devices.first(where: { $0.uid == uid }) else {
            return
        }

        if !Audio.setInputVolume(volume, device.id) {
            NSLog("MicPinPlus: failed to restore the input volume of \(device.name)")
        }
    }

    private func announceChange(_ state: State) {
        guard let decision = settledDecision(state), gate.shouldAnnounce(decision), let mic = decision.mic else {
            return
        }

        announce(L10n.notice(mic.name, decision.reason))
    }

    // MARK: Notices

    private func announce(_ text: String) {
        if Prefs.showsNotices {
            notice.show(text, below: statusItem.button)
        }
    }

    private func lookAgainSoon() {
        settle?.cancel()

        let work = DispatchWorkItem { [weak self] in self?.evaluate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
        settle = work
    }

    /// Every change the user makes goes through here.
    private func apply(_ state: State) {
        let previous = Prefs.override
        Prefs.save(state)
        fight.reset()

        if let previous, state.override == nil, let mic = state.returnMic(leaving: previous) {
            select(mic, among: Audio.inputDevices())
        }

        evaluate()
        settings?.reload()
    }

    private func change(_ edit: (inout State) -> Void) {
        var state = State.current(Audio.inputDevices())
        edit(&state)
        apply(state)
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true

        if startsTestOnOpen {
            startsTestOnOpen = false
            startTest()
        }

        fill(menu, with: menuModel())
    }

    private func menuModel() -> MenuModel {
        let devices = Audio.inputDevices()
        let state = State.current(devices)
        let current = devices.first { $0.uid == state.currentMic?.uid }
        let sound = Audio.sound(of: state.output, among: devices)
        let isStuck = stuck.isStuck && sound.map { isSoundStuck(state, $0) } == true

        return MenuModel(state: state, devices: devices,
                         isOriginalRunning: !BundleID.running(BundleID.original).isEmpty,
                         shortcut: isShortcutTaken ? nil : Prefs.hotKey?.display,
                         volume: current.flatMap { Audio.inputVolume($0.id) },
                         sound: sound, isStuck: isStuck, reconnects: Prefs.reconnects,
                         isReconnecting: isReconnecting, test: test == nil ? nil : levels, turn: turn)
    }

    private func fill(_ menu: NSMenu, with model: MenuModel) {
        shownInMenu = model.signature
        menu.removeAllItems()
        menuItems(model, menuActions()).forEach(menu.addItem)
    }

    /// Redoes an open menu when what it shows is no longer so.
    private func refreshMenu(always: Bool = false) {
        guard isMenuOpen else {
            return
        }

        let model = menuModel()

        if always || model.signature != shownInMenu {
            fill(menu, with: model)
        }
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
            useForHour: { [weak self] mic in
                self?.change { $0.useTemporarily(mic, .until(Date() + 3600)) }
            },
            useUntilDisconnect: { [weak self] mic in
                self?.change { $0.useTemporarily(mic, .untilDisconnect) }
            },
            setListState: { [weak self] listState, mic in
                self?.change { $0.setListState(listState, for: DeviceRef(mic)) }
            },
            deleteRule: { [weak self] output in
                self?.change { $0.rules = removingRules(for: output, from: $0.rules) }
            },
            toggleTest: { [weak self] in
                self?.toggleTest()
            },
            quitOriginal: {
                BundleID.running(BundleID.original).forEach { $0.terminate() }
            },
            setEnabled: { [weak self] isOn in
                self?.change { $0.isPaused = !isOn }
                // Once the switch has finished sliding.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self?.refreshMenu(always: true) }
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
            },
            setVolume: { volume, mic in
                guard let device = Audio.inputDevices().first(where: { $0.uid == mic.uid }),
                      Audio.setInputVolume(volume, device.id) else {
                    return
                }

                Prefs.volumes[mic.uid] = volume
            },
            reconnect: { [weak self] in
                self?.reconnectHeadset()
            },
            openBluetoothSettings: {
                guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else {
                    return
                }

                NSWorkspace.shared.open(url)
            }
        )
    }

    private func openSettings() {
        if settings == nil {
            settings = SettingsController(SettingsActions(
                state: { State.current(Audio.inputDevices()) },
                apply: { [weak self] in self?.apply($0) },
                languageChanged: { [weak self] in self?.soundChanged() },
                iconChanged: { [weak self] in self?.soundChanged() },
                reconnectEnabled: { [weak self] in self?.link.requestPermission() },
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
