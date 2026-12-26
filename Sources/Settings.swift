import AppKit
import ServiceManagement

/// What the settings window reads and changes.
struct SettingsActions {
    var state: () -> State
    var apply: (State) -> Void = { _ in }
    var languageChanged: () -> Void = {}
    var iconChanged: () -> Void = {}
    var reconnectEnabled: () -> Void = {}
    var isShortcutTaken: () -> Bool = { false }
    var setShortcut: (HotKey?) -> Bool = { _ in true }
    var setRecording: (Bool) -> Void = { _ in }
}

final class SettingsController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)

    private let actions: SettingsActions
    private var table = NSTableView()
    private var tableHeight: NSLayoutConstraint?
    private var state: State
    private var rows: [MicRow] = []
    private let recorder = NSButton()
    private let warning = NSTextField(wrappingLabelWithString: "")
    private var warningRow: NSView?
    private var keyMonitor: Any?
    private let updateButton = NSButton()
    private let updateStatus = NSTextField(labelWithString: "")
    /// What the last check found; kept while the window lives.
    private var update: Project.Update?

    private static let width: CGFloat = 480
    private static let margin: CGFloat = 20
    private static let cardWidth = width - 2 * margin
    private static let rowHeight: CGFloat = 36
    private static let visibleRows = 8
    private static let dragType = NSPasteboard.PasteboardType("io.github.wendersonrodrigues.micpinplus.row")
    private static let states: [MicListState] = [.reserve, .unlisted, .blocked]

    init(_ actions: SettingsActions) {
        self.actions = actions
        self.state = actions.state()
        super.init()

        window.isReleasedWhenClosed = false
        window.delegate = self
        rebuild()
        window.center()
    }

    func show() {
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func reload() {
        state = actions.state()
        rows = micRows(state.lists, mics: state.mics)
        table.reloadData()

        var visible = min(max(rows.count, 1), Self.visibleRows)
        tableHeight?.constant = CGFloat(visible) * Self.rowHeight

        // On a small screen the list scrolls rather than the window running off it.
        if let content = window.contentView, let screen = window.screen ?? NSScreen.main {
            let frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: content.fittingSize))
            let excess = frame.height - screen.visibleFrame.height

            if excess > 0 {
                visible = max(min(visible, 2), visible - Int((excess / Self.rowHeight).rounded(.up)))
                tableHeight?.constant = CGFloat(visible) * Self.rowHeight
            }
        }

        fit()
    }

    // The window is exactly as tall as its content, growing downwards.
    private func fit() {
        guard let content = window.contentView else {
            return
        }

        let top = window.frame.maxY
        window.setContentSize(content.fittingSize)
        window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top))
    }

    // Labels are set once, so a new language means new views.
    private func rebuild() {
        stopRecording()
        window.title = L10n.settingsTitle

        let language = NSPopUpButton()
        language.addItems(withTitles: ["Português (Brasil)", "English"])
        language.selectItem(at: L10n.language == .ptBR ? 0 : 1)
        language.target = self
        language.action = #selector(languageChosen(_:))
        language.setAccessibilityLabel(L10n.languageLabel)

        let login = toggle(L10n.openAtLogin, isOn: SMAppService.mainApp.status == .enabled,
                           action: #selector(loginToggled(_:)))
        let notices = toggle(L10n.showNotices, isOn: Prefs.showsNotices, action: #selector(noticesToggled(_:)))

        let general = card([
            row(L10n.languageLabel, language),
            row(L10n.openAtLogin, login),
            row(L10n.showNotices, notices),
        ])
        let sound = soundCard()

        warning.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        warning.textColor = .systemRed
        let warningRow = padded(warning, vertical: 8)
        self.warningRow = warningRow

        let shortcut = card([row(L10n.shortcutLabel, shortcutControls()), warningRow], separated: false)

        let hint = NSTextField(wrappingLabelWithString: L10n.microphonesHint)
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = Self.cardWidth - 24
        hint.widthAnchor.constraint(equalToConstant: Self.cardWidth - 24).isActive = true

        let mics = card([micTable()])

        let about = aboutCard()
        let sections: [NSView] = [
            about,
            sectionHeader(L10n.general), general,
            sectionHeader(L10n.headsetSound), sound,
            sectionHeader(L10n.quickSwitchSection), shortcut,
            sectionHeader(L10n.microphonesLabel), padded(hint, vertical: 0), mics,
        ]
        let stack = NSStackView(views: sections)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(16, after: about)
        stack.setCustomSpacing(16, after: general)
        stack.setCustomSpacing(16, after: sound)
        stack.setCustomSpacing(16, after: shortcut)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: Self.margin, bottom: Self.margin, right: Self.margin)
        stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true

        window.contentView = stack
        reload()
    }

    // MARK: About

    private func aboutCard() -> NSView {
        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)

        let name = NSTextField(labelWithString: "MicPin+")
        name.font = .systemFont(ofSize: 17, weight: .semibold)

        let version = NSTextField(labelWithString: L10n.version(Project.version))
        version.textColor = .secondaryLabelColor
        version.isSelectable = true

        updateStatus.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let texts = NSStackView(views: [name, version, updateStatus])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 2

        updateButton.bezelStyle = .rounded
        updateButton.target = self
        updateButton.action = #selector(updateClicked)
        showUpdate()

        let header = NSView()

        for view in [icon, texts, updateButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(view)
            view.centerYAnchor.constraint(equalTo: header.centerYAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            header.heightAnchor.constraint(equalToConstant: 84),
            // The drawing leaves its own margin inside the image.
            icon.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 6),
            icon.widthAnchor.constraint(equalToConstant: 72),
            icon.heightAnchor.constraint(equalToConstant: 72),
            texts.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: updateButton.leadingAnchor, constant: -8),
            updateButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -12),
        ])

        let license = NSTextField(labelWithString: "MIT")
        license.textColor = .secondaryLabelColor
        let licenseControls = NSStackView(views: [license, link(L10n.licenseLabel, #selector(licenseClicked))])
        licenseControls.spacing = 8

        return card([
            header,
            row(L10n.projectLabel, link(L10n.projectLabel, #selector(projectClicked))),
            row(L10n.licenseLabel, licenseControls),
        ])
    }

    /// A small button that leads to a page; the label is for VoiceOver.
    private func link(_ label: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: L10n.visit, target: self, action: action)
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.setAccessibilityLabel("\(L10n.visit): \(label)")

        return button
    }

    private func showUpdate() {
        updateButton.isEnabled = true
        updateButton.title = L10n.checkForUpdates
        updateButton.keyEquivalent = ""
        updateStatus.textColor = .secondaryLabelColor
        updateStatus.isHidden = update == nil

        switch update {
        case .latest:
            updateStatus.stringValue = L10n.isUpToDate
        case .available(let version):
            updateStatus.stringValue = L10n.isAvailable(version)
            updateStatus.textColor = .controlAccentColor
            updateButton.title = L10n.download
            updateButton.keyEquivalent = "\r"
        case .unknown:
            updateStatus.stringValue = L10n.checkFailed
        case nil:
            break
        }
    }

    // Downloading and replacing the app is left to the user, on the release page.
    @objc private func updateClicked() {
        if case .available = update {
            NSWorkspace.shared.open(Project.latestRelease)
            return
        }

        updateButton.isEnabled = false
        updateButton.title = L10n.checking

        Project.checkForUpdate { [weak self] in
            self?.update = $0
            self?.showUpdate()
            self?.announceUpdate()
        }
    }

    private func announceUpdate() {
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: updateStatus.stringValue])
    }

    @objc private func projectClicked() {
        NSWorkspace.shared.open(Project.home)
    }

    @objc private func licenseClicked() {
        NSWorkspace.shared.open(Project.license)
    }

    private func soundCard() -> NSView {
        let warns = toggle(L10n.warnWhenStuck, isOn: Prefs.warnsWhenStuck, action: #selector(warningToggled(_:)))
        let quality = toggle(L10n.showQualityInMenuBar, isOn: Prefs.showsQualityInMenuBar,
                             action: #selector(menuBarQualityToggled(_:)))
        let reconnect = toggle(L10n.reconnectWithClick, isOn: Prefs.reconnects,
                               action: #selector(reconnectToggled(_:)))

        let hint = NSTextField(wrappingLabelWithString: L10n.reconnectHint)
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = Self.cardWidth - 24

        // The hint tucks up under its own row, with no hairline between.
        let explained = NSStackView(views: [row(L10n.reconnectWithClick, reconnect), padded(hint, vertical: 0)])
        explained.orientation = .vertical
        explained.alignment = .leading
        explained.spacing = 0
        explained.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 9, right: 0)

        for view in explained.arrangedSubviews {
            view.widthAnchor.constraint(equalToConstant: Self.cardWidth).isActive = true
        }

        return card([
            row(L10n.warnWhenStuck, warns),
            row(L10n.showQualityInMenuBar, quality),
            explained,
        ])
    }

    // MARK: Layout

    private func sectionHeader(_ title: String) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        label.textColor = .secondaryLabelColor

        return padded(label, vertical: 0)
    }

    private func padded(_ view: NSView, vertical: CGFloat) -> NSView {
        let container = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            view.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -12),
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: vertical),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -vertical),
        ])

        return container
    }

    /// Label on the left, control on the right.
    private func row(_ title: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: title)
        let container = NSView()

        for view in [label, control] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
            view.centerYAnchor.constraint(equalTo: container.centerYAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            container.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            control.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
        ])

        return container
    }

    private func card(_ views: [NSView], separated: Bool = true) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 0

        for (index, view) in views.enumerated() {
            if separated && index > 0 {
                let line = Hairline()
                stack.addArrangedSubview(line)
                line.widthAnchor.constraint(equalToConstant: Self.cardWidth - 24).isActive = true
            }

            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalToConstant: Self.cardWidth).isActive = true
        }

        let card = CardView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])

        return card
    }

    private func toggle(_ label: String, isOn: Bool, action: Selector) -> NSSwitch {
        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.state = isOn ? .on : .off
        toggle.target = self
        toggle.action = action
        toggle.setAccessibilityLabel(label)

        return toggle
    }

    // MARK: Shortcut

    private func shortcutControls() -> NSView {
        recorder.bezelStyle = .rounded
        recorder.target = self
        recorder.action = #selector(recordShortcut)

        let clear = NSButton(title: L10n.clear, target: self, action: #selector(clearShortcut))

        showShortcut()

        if actions.isShortcutTaken(), let hotKey = Prefs.hotKey {
            warn(L10n.shortcutInUse(hotKey.display))
        } else {
            warn(nil)
        }

        let row = NSStackView(views: [recorder, clear])
        row.spacing = 8

        return row
    }

    private func showShortcut() {
        recorder.title = Prefs.hotKey?.display ?? L10n.noShortcut
        recorder.setAccessibilityLabel("\(L10n.shortcutLabel) \(recorder.title)")
    }

    // Takes no room unless there is something to say.
    private func warn(_ text: String?) {
        warning.stringValue = text ?? ""
        warningRow?.isHidden = text == nil
        fit()
    }

    @objc private func recordShortcut() {
        guard keyMonitor == nil else {
            return
        }

        actions.setRecording(true)
        recorder.title = L10n.typeShortcut
        warn(nil)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.record(event)
            return nil
        }
    }

    private func record(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // Escape on its own cancels.
        if event.keyCode == 53, modifiers.isEmpty {
            stopRecording()
            return
        }

        guard let hotKey = HotKey(event: event) else {
            return
        }

        stopRecording()

        if !actions.setShortcut(hotKey) {
            warn(L10n.shortcutInUse(hotKey.display))
        }

        showShortcut()
    }

    private func stopRecording() {
        guard let monitor = keyMonitor else {
            return
        }

        NSEvent.removeMonitor(monitor)
        keyMonitor = nil
        actions.setRecording(false)
        showShortcut()
    }

    @objc private func clearShortcut() {
        stopRecording()
        _ = actions.setShortcut(nil)
        warn(nil)
        showShortcut()
    }

    func windowDidResignKey(_ notification: Notification) {
        stopRecording()
    }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
    }

    private func micTable() -> NSView {
        table = NSTableView()

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("mic"))
        column.width = Self.cardWidth

        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([Self.dragType])
        table.setAccessibilityLabel(L10n.microphonesLabel)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let height = scroll.heightAnchor.constraint(equalToConstant: Self.rowHeight)
        height.isActive = true
        tableHeight = height

        return scroll
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let mic = rows[row]
        let cell = NSTableCellView()
        let tint: NSColor = mic.isConnected ? .labelColor : .secondaryLabelColor

        // Only reserve entries can be dragged; the others keep the alignment.
        let handle = symbol(mic.state == .reserve ? "line.3.horizontal" : nil, tint: .tertiaryLabelColor)
        let glyph = symbol(deviceSymbol(mic), tint: .secondaryLabelColor)

        let name = mic.isConnected ? mic.ref.name : L10n.notConnected(mic.ref.name)
        let label = NSTextField(labelWithString: name)
        label.lineBreakMode = .byTruncatingTail
        label.textColor = tint
        label.toolTip = name
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let popup = NSPopUpButton()
        popup.addItems(withTitles: [L10n.inReserve, L10n.unlisted, L10n.neverUseShort])
        popup.selectItem(at: Self.states.firstIndex(of: mic.state) ?? 1)
        popup.controlSize = .small
        popup.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        popup.tag = row
        popup.target = self
        popup.action = #selector(stateChosen(_:))
        popup.setAccessibilityLabel(mic.ref.name)

        var views: [NSView] = [handle, glyph, label, popup]

        if row > 0 {
            views.append(Hairline())
        }

        for view in views {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }

        for view in [handle, glyph, label, popup] {
            view.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
        }

        NSLayoutConstraint.activate([
            handle.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            handle.widthAnchor.constraint(equalToConstant: 16),
            glyph.leadingAnchor.constraint(equalTo: handle.trailingAnchor, constant: 8),
            glyph.widthAnchor.constraint(equalToConstant: 20),
            label.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: popup.leadingAnchor, constant: -8),
            popup.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            popup.widthAnchor.constraint(equalToConstant: 120),
        ])

        if let line = views.last as? Hairline {
            NSLayoutConstraint.activate([
                line.topAnchor.constraint(equalTo: cell.topAnchor),
                line.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
                line.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
            ])
        }

        return cell
    }

    private func symbol(_ name: String?, tint: NSColor) -> NSImageView {
        let view = NSImageView()
        view.image = name.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "mic", accessibilityDescription: nil)
        }
        view.contentTintColor = tint

        return view
    }

    private func deviceSymbol(_ row: MicRow) -> String {
        switch state.mics.first(where: { $0.uid == row.ref.uid })?.transport {
        case .builtIn: return "laptopcomputer"
        case .bluetooth: return "wave.3.right"
        case .usb: return "cable.connector"
        case .continuity: return "iphone"
        case .virtual: return "square.stack.3d.up"
        case .other, nil: return "mic"
        }
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard rows[row].state == .reserve else {
            return nil
        }

        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.dragType)

        return item
    }

    // Reserve rows come first, so a table row is also a reserve index.
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        operation == .above && row <= state.reserve.count ? .move : []
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let source = info.draggingPasteboard.string(forType: Self.dragType).flatMap(Int.init) else {
            return false
        }

        var changed = actions.state()
        changed.lists.move(from: source, to: row)
        actions.apply(changed)

        return true
    }

    // MARK: Actions

    @objc private func stateChosen(_ sender: NSPopUpButton) {
        guard rows.indices.contains(sender.tag) else {
            return
        }

        var changed = actions.state()
        changed.setListState(Self.states[sender.indexOfSelectedItem], for: rows[sender.tag].ref)

        // The popup is inside the table that is about to be reloaded.
        DispatchQueue.main.async { [actions] in actions.apply(changed) }
    }

    @objc private func languageChosen(_ sender: NSPopUpButton) {
        L10n.language = sender.indexOfSelectedItem == 0 ? .ptBR : .en
        Prefs.language = L10n.language
        actions.languageChanged()

        DispatchQueue.main.async { [weak self] in self?.rebuild() }
    }

    @objc private func noticesToggled(_ sender: NSSwitch) {
        Prefs.showsNotices = sender.state == .on
    }

    @objc private func warningToggled(_ sender: NSSwitch) {
        Prefs.warnsWhenStuck = sender.state == .on
    }

    @objc private func menuBarQualityToggled(_ sender: NSSwitch) {
        Prefs.showsQualityInMenuBar = sender.state == .on
        actions.iconChanged()
    }

    @objc private func reconnectToggled(_ sender: NSSwitch) {
        Prefs.reconnects = sender.state == .on

        if Prefs.reconnects {
            actions.reconnectEnabled()
        }
    }

    @objc private func loginToggled(_ sender: NSSwitch) {
        do {
            if sender.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("MicPinPlus: login item toggle failed: \(error.localizedDescription)")
            sender.state = sender.state == .on ? .off : .on

            let alert = NSAlert()
            alert.messageText = L10n.loginItemFailed
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.beginSheetModal(for: window)
        }
    }
}

/// A grouped box in the manner of System Settings.
private final class CardView: NSView {
    private static let fill = NSColor(name: "MicPinPlusCard") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.05)
            : NSColor.black.withAlphaComponent(0.035)
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
    }
}

private final class Hairline: NSView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        bounds.fill()
    }
}
