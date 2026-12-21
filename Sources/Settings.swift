import AppKit
import ServiceManagement

/// What the settings window reads and changes.
struct SettingsActions {
    var state: () -> State
    var apply: (State) -> Void = { _ in }
    var languageChanged: () -> Void = {}
    var isShortcutTaken: () -> Bool = { false }
    var setShortcut: (HotKey?) -> Bool = { _ in true }
    var setRecording: (Bool) -> Void = { _ in }
}

final class SettingsController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)

    private let actions: SettingsActions
    private var table = NSTableView()
    private var state: State
    private var rows: [MicRow] = []
    private let recorder = NSButton()
    private let warning = NSTextField(labelWithString: "")
    private var keyMonitor: Any?

    private static let width: CGFloat = 480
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

        let login = NSButton(checkboxWithTitle: L10n.openAtLogin, target: self,
                             action: #selector(loginToggled(_:)))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off

        let form = NSGridView(views: [
            [NSTextField(labelWithString: L10n.languageLabel), language],
            [NSGridCell.emptyContentView, login],
            [NSTextField(labelWithString: L10n.shortcutLabel), shortcutControls()],
            [NSGridCell.emptyContentView, warning],
        ])
        form.column(at: 0).xPlacement = .trailing
        form.rowAlignment = .firstBaseline
        form.rowSpacing = 10

        let heading = NSTextField(labelWithString: L10n.microphonesLabel)
        heading.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)

        let hint = NSTextField(wrappingLabelWithString: L10n.microphonesHint)
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [form, heading, hint, micTable()])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(20, after: form)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        hint.widthAnchor.constraint(equalToConstant: Self.width - 40).isActive = true

        window.contentView = stack
        window.setContentSize(stack.fittingSize)
        reload()
    }

    // MARK: Shortcut

    private func shortcutControls() -> NSView {
        recorder.bezelStyle = .rounded
        recorder.target = self
        recorder.action = #selector(recordShortcut)

        let clear = NSButton(title: L10n.clear, target: self, action: #selector(clearShortcut))

        warning.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        warning.textColor = .systemRed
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

    private func warn(_ text: String?) {
        warning.stringValue = text ?? " "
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

        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        name.width = 258
        let choice = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("choice"))
        choice.width = 126

        table.addTableColumn(name)
        table.addTableColumn(choice)
        table.headerView = nil
        table.rowHeight = 28
        table.style = .inset
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([Self.dragType])
        table.setAccessibilityLabel(L10n.microphonesLabel)

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.widthAnchor.constraint(equalToConstant: Self.width - 40).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 220).isActive = true

        return scroll
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let mic = rows[row]
        let cell = NSTableCellView()
        let content: NSView

        if column?.identifier.rawValue == "name" {
            // The position tells reserve entries apart from the rest.
            let name = mic.isConnected ? mic.ref.name : L10n.notConnected(mic.ref.name)
            let label = NSTextField(labelWithString: mic.state == .reserve ? "\(row + 1).  \(name)" : name)
            label.lineBreakMode = .byTruncatingTail
            label.textColor = mic.isConnected ? .labelColor : .secondaryLabelColor
            label.toolTip = name
            content = label
        } else {
            let popup = NSPopUpButton()
            popup.addItems(withTitles: [L10n.inReserve, L10n.unlisted, L10n.neverUseShort])
            popup.selectItem(at: Self.states.firstIndex(of: mic.state) ?? 1)
            popup.controlSize = .small
            popup.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            popup.tag = row
            popup.target = self
            popup.action = #selector(stateChosen(_:))
            popup.setAccessibilityLabel(mic.ref.name)
            content = popup
        }

        content.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])

        return cell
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

    @objc private func loginToggled(_ sender: NSButton) {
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
