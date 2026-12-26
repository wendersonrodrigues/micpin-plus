import AppKit

// MARK: - Menu contents

/// Everything the menu shows, so it can also be drawn from made-up devices.
struct MenuModel {
    var state: State
    var devices: [AudioDevice]
    var isOriginalRunning = false
    /// The shortcut as shown, when it is registered.
    var shortcut: String?
    /// Of the mic in use; nil when it cannot be adjusted.
    var volume: Float?
    /// nil on the internal speaker.
    var sound: Sound?
    /// Confirmed, not merely seen at this instant.
    var isStuck = false
    /// Whether the user has allowed reconnecting with a click.
    var reconnects = false
    var isReconnecting = false
    /// Set while the mic is being tried.
    var test: LevelFeed?
    /// The quick switch that has just been clicked, while its icon turns.
    var turn: Turn?

    /// Everything that shows, so an open menu is redone only for a reason. The
    /// pause is left out: the switch shows it by itself.
    var signature: [String] {
        var parts = devices.map { "\($0.uid) \($0.name) \(state.isBlocked($0.mic))" }
        parts.append(state.currentMicUID ?? "-")
        parts.append(state.output?.uid ?? "-")
        parts.append(state.rule?.mic.uid ?? "-")
        parts.append(state.override.map { "\($0.kind) \($0.mic.uid)" } ?? "-")
        parts.append(decide(state).mic?.uid ?? "-")
        parts.append(sound.map { "\($0.sampleRate) \($0.isHeadsetMicInUse)" } ?? "-")
        parts.append("\(isStuck) \(isReconnecting) \(isOriginalRunning) \(test != nil)")

        return parts
    }
}

/// One turn of the quick switch icon. Kept by start time, so a menu redone
/// halfway picks it up where it was.
struct Turn {
    static let duration: TimeInterval = 0.5

    var start: Date
    var isBack: Bool

    /// Degrees still to go; nil once done.
    func angle(at now: Date) -> CGFloat? {
        let progress = now.timeIntervalSince(start) / Self.duration

        guard (0..<1).contains(progress) else {
            return nil
        }

        return CGFloat(360 * pow(1 - progress, 3)) * (isBack ? -1 : 1)
    }
}

struct MenuActions {
    var quickSwitch: () -> Void = {}
    var returnToAutomatic: () -> Void = {}
    var choose: (Mic) -> Void = { _ in }
    var useForHour: (Mic) -> Void = { _ in }
    var useUntilDisconnect: (Mic) -> Void = { _ in }
    var setListState: (MicListState, Mic) -> Void = { _, _ in }
    var deleteRule: (Output) -> Void = { _ in }
    var toggleTest: () -> Void = {}
    var quitOriginal: () -> Void = {}
    var setEnabled: (Bool) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var openSoundSettings: () -> Void = {}
    var quit: () -> Void = {}
    var setVolume: (Float, Mic) -> Void = { _, _ in }
    var reconnect: () -> Void = {}
    var openBluetoothSettings: () -> Void = {}
}

/// A menu item that carries what it does.
final class ClosureItem: NSMenuItem {
    let run: () -> Void

    init(_ title: String, keyEquivalent: String = "", run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: keyEquivalent)
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() {
        run()
    }
}

func menuItems(_ model: MenuModel, _ actions: MenuActions) -> [NSMenuItem] {
    let state = model.state
    let headset = state.output.flatMap { $0.isInternalSpeaker ? nil : $0 }
    let header = headset.map { L10n.microphoneWith($0.name) } ?? L10n.microphone

    // An unplugged choice still gets a row, so it is visible rather than
    // silently missing from the list.
    var absent: String?

    if let ref = state.rule?.mic, ref.resolve(in: state.mics) == nil {
        absent = L10n.notConnected(ref.name)
    }

    // Widest row decides the menu width, so every custom view agrees.
    let labels = model.devices.map(\.name) + [absent].compactMap { $0 }
        + (model.isOriginalRunning ? [L10n.quitOriginal] : [])

    let quality = QualityRow(model)
    let width = max(Style.menuWidth(labels, hasPins: headset != nil), quality?.width ?? 0)

    // The mic being held; while paused, the one that would be.
    let active = (state.isPaused ? automatic(state) : decide(state)).mic ?? state.currentMic
    let isPassing = !state.isPaused && state.overrideMic != nil

    var items: [NSMenuItem] = []

    if let quality {
        items.append(qualityItem(quality, width: width,
                                 run: model.reconnects ? actions.reconnect : actions.openBluetoothSettings))
    }

    // A quick switch is undone where it was made.
    if let override = state.override, override.kind != .quick {
        items.append(actionItem(L10n.returnToAutomatic, width: width,
                                shortcut: L10n.remaining(override.kind, now: state.now),
                                run: actions.returnToAutomatic))
    }

    if let current = state.currentMic {
        items.append(volumeItem(current, model, width: width, actions: actions))
    }

    if let test = model.test {
        items.append(viewItem(MeterRowView(test, width: width)))
    }

    items.append(.separator())

    let quick = QuickRow(state, header: header)
    let quickItem = ClosureItem(quick.accessibilityLabel, run: actions.quickSwitch)
    quickItem.isEnabled = quick.isEnabled
    quickItem.view = QuickSwitchRowView(quick, shortcut: model.shortcut, turn: model.turn, width: width)
    items.append(quickItem)

    for device in model.devices {
        let use = device.uid != active?.uid ? DeviceRowView.Use.none : isPassing ? .passing : .active
        items.append(deviceItem(device, use: use, state: state, width: width, actions: actions))
    }

    if model.devices.isEmpty {
        items.append(viewItem(SectionHeaderView(title: L10n.noInputDevices, width: width)))
    }

    if let absent, let headset {
        let item = ClosureItem(absent) {}
        item.isEnabled = false
        // Still pinned, and this is where it can be let go.
        let pin = PinButtonView(isPinned: true, label: L10n.unpin(headset.name)) { actions.deleteRule(headset) }
        item.view = DeviceRowView(title: absent, symbolName: "mic", use: .none, isAvailable: false,
                                  hasSubmenu: false, pin: pin, width: width)
        items.append(item)
    }

    if model.isOriginalRunning {
        items.append(.separator())
        items.append(actionItem(L10n.quitOriginal, width: width, run: actions.quitOriginal))
    }

    items.append(.separator())

    items += footerItems(isOn: !state.isPaused, width: width, actions: actions)

    // A view hides its item's title, but the menu still makes room for it.
    for item in items where item.view != nil && Style.textWidth(item.title) + 60 > width {
        item.title = ""
    }

    return items
}

/// The switch and the three buttons, on one row.
private func footerItems(isOn: Bool, width: CGFloat, actions: MenuActions) -> [NSMenuItem] {
    let buttons = [
        IconButtonView(symbolName: "gearshape", label: L10n.appSettings, run: actions.openSettings),
        IconButtonView(symbolName: "speaker.wave.2", label: L10n.soundSettings, run: actions.openSoundSettings),
        IconButtonView(symbolName: "power", label: L10n.quit, run: actions.quit),
    ]
    let footer = FooterRowView(isOn: isOn, buttons: buttons, width: width, onToggle: actions.setEnabled)
    // The action exists for Return and Space; a mouse click is handled by the
    // view itself and never routed here, so it cannot double-fire.
    let item = ClosureItem(L10n.appEnabled) { [weak footer] in footer?.flip() }
    item.view = footer

    // Buttons have no key equivalents, so hidden items keep them working.
    let shortcuts = [
        ClosureItem(L10n.appSettings, keyEquivalent: ",", run: actions.openSettings),
        ClosureItem(L10n.quit, keyEquivalent: "q", run: actions.quit),
    ]

    for shortcut in shortcuts {
        shortcut.isHidden = true
        shortcut.allowsKeyEquivalentWhenHidden = true
    }

    return [item] + shortcuts
}

private func qualityItem(_ row: QualityRow, width: CGFloat, run: @escaping () -> Void) -> NSMenuItem {
    let item = ClosureItem(row.accessibilityLabel, run: run)
    item.isEnabled = row.isEnabled
    item.view = QualityRowView(row, width: width)

    return item
}

private func viewItem(_ view: NSView) -> NSMenuItem {
    let item = NSMenuItem()
    item.isEnabled = false
    item.view = view

    return item
}

private func volumeItem(_ mic: Mic, _ model: MenuModel, width: CGFloat, actions: MenuActions) -> NSMenuItem {
    let canTry = canHearYourself(on: model.state.output)
    let isTrying = model.test != nil
    let label = isTrying ? L10n.stopTrying : canTry ? L10n.tryMic : L10n.tryNeedsHeadset
    let test = DiscButtonView(symbolName: isTrying ? "stop.fill" : "headphones", label: label, isOn: isTrying,
                              isEnabled: canTry, run: actions.toggleTest)

    let item = NSMenuItem()
    item.view = VolumeRowView(volume: model.volume, button: test, width: width) { actions.setVolume($0, mic) }

    return item
}

private func actionItem(_ title: String, width: CGFloat, shortcut: String? = nil,
                        run: @escaping () -> Void) -> NSMenuItem {
    let item = ClosureItem(title, run: run)
    item.view = ActionRowView(title: title, shortcut: shortcut, width: width)

    return item
}

private func deviceItem(_ device: AudioDevice, use: DeviceRowView.Use, state: State, width: CGFloat,
                        actions: MenuActions) -> NSMenuItem {
    let mic = device.mic
    let headset = state.output.flatMap { $0.isInternalSpeaker ? nil : $0 }
    let isPinned = state.rule?.mic.resolve(in: state.mics)?.uid == mic.uid

    let togglePin = {
        if let headset, isPinned {
            actions.deleteRule(headset)
        } else {
            actions.choose(mic)
        }
    }
    let pin = headset.map {
        PinButtonView(isPinned: isPinned, label: isPinned ? L10n.unpin($0.name) : L10n.pin($0.name),
                      run: togglePin)
    }

    let item = ClosureItem(device.name) { actions.choose(mic) }
    item.view = DeviceRowView(title: device.name, symbolName: device.symbolName, use: use,
                              isAvailable: true, hasSubmenu: true, pin: pin, width: width)

    let submenu = NSMenu()
    submenu.autoenablesItems = false

    // The keyboard's way to the pin.
    let always = ClosureItem(headset.map { L10n.alwaysUseWith($0.name) } ?? L10n.useAsPreferred, run: togglePin)
    always.state = isPinned ? .on : .off
    submenu.addItem(always)
    submenu.addItem(ClosureItem(L10n.useForHour) { actions.useForHour(mic) })
    submenu.addItem(ClosureItem(L10n.useUntilDisconnect) { actions.useUntilDisconnect(mic) })
    submenu.addItem(.separator())

    let isBlocked = state.isBlocked(mic)
    let never = ClosureItem(L10n.neverUse) {
        actions.setListState(isBlocked ? .unlisted : .blocked, mic)
    }
    never.state = isBlocked ? .on : .off
    submenu.addItem(never)

    // Setting a submenu replaces the item's action, so a click on the row is
    // run by the view instead.
    item.submenu = submenu

    return item
}

/// The heading of the mic list, which says what the quick switch would do when
/// pointed at.
struct QuickRow {
    let title: String
    /// Shown in place of the title on hover or keyboard highlight.
    let action: String?
    let isEnabled: Bool
    /// Whether clicking undoes a passing choice rather than making one.
    let isOn: Bool
    private let current: String

    init(_ state: State, header: String) {
        let target = quickSwitchTarget(state)

        title = header
        isEnabled = target != nil
        current = L10n.currently(state.currentMic?.name ?? L10n.unknownMic, L10n.reason(decide(state).reason))

        switch target {
        case .switchTo(let mic):
            action = L10n.switchTo(mic.name)
            isOn = false
        case .backTo(let mic):
            action = mic.map { L10n.backTo($0.name) } ?? L10n.returnToAutomatic
            isOn = true
        case nil:
            action = state.isPaused ? nil : L10n.noOtherMic
            isOn = false
        }
    }

    var accessibilityLabel: String {
        [action, current].compactMap { $0 }.joined(separator: ". ")
    }
}

/// How the headset sounds, and what can be done when it is stuck.
struct QualityRow {
    /// nil while reconnecting.
    var quality: SoundQuality?
    var title = L10n.reconnecting
    var subtitle: String?
    /// Shown in place of the title on hover or keyboard highlight. Only a stuck
    /// headset has one.
    var action: String?
    var rate: String?

    var isEnabled: Bool { action != nil }

    init?(_ model: MenuModel) {
        // Shown even though the output is elsewhere while the headset is away.
        guard !model.isReconnecting else {
            return
        }

        guard let sound = model.sound, let quality = sound.quality else {
            return nil
        }

        self.quality = quality
        title = L10n.soundTitle(quality)
        rate = L10n.kilohertz(sound.sampleRate)

        let isTryingHeadsetMic = model.test != nil && model.state.currentMicUID != nil
            && model.state.output.flatMap { pairedMic(for: $0, in: model.state.mics) }?.uid == model.state.currentMicUID

        if isTryingHeadsetMic, quality != .full {
            subtitle = L10n.tryUsesHeadsetMic
        } else if model.isStuck {
            subtitle = L10n.stuckSubtitle
            action = model.reconnects ? L10n.reconnect : L10n.openBluetoothSettings
        } else if quality != .full, sound.isHeadsetMicInUse, model.state.output?.isBluetoothHeadset == true {
            subtitle = L10n.headsetMicInUse
        }
    }

    var accessibilityLabel: String {
        [action, title, rate, subtitle].compactMap { $0 }.joined(separator: ". ")
    }

    // The rate shares the title's line only.
    var width: CGFloat {
        let trailing = rate.map { Style.textWidth($0) + Style.gap } ?? 0
        let titles = [title, action].compactMap { $0 }.map { Style.textWidth($0) }.max() ?? 0
        let subtitle = subtitle.map { Style.textWidth($0, font: Style.subtitleFont) } ?? 0

        return Style.badgedWidth(max(titles + trailing, subtitle))
    }
}

// MARK: - Status icon

/// How open the wave is. Closing it is for a Bluetooth headset, and only if
/// wanted there; anything else has no quality to show.
func statusOpenness(_ state: State, sound: Sound?, showsQuality: Bool) -> CGFloat {
    guard showsQuality, state.output?.isBluetoothHeadset == true, let quality = sound?.quality else {
        return 1
    }

    return quality.openness
}

func statusImage(_ state: State, openness: CGFloat) -> NSImage {
    let mark: GlyphMark

    if state.isPaused {
        mark = .paused
    } else if state.isWantedMicMissing {
        mark = .missing
    } else if decide(state).mic == nil {
        mark = .idle
    } else {
        mark = .normal
    }

    return statusGlyph(mark, dotted: !state.isPaused && state.overrideMic != nil, openness: openness)
}

func statusLabel(_ state: State, sound: Sound?) -> String {
    let quality = state.output?.isBluetoothHeadset == true ? sound?.quality : nil

    return quality.map { "MicPin+, \(L10n.soundTitle($0))" } ?? "MicPin+"
}

// MARK: - Menu row views

// A stock NSMenu cannot look like the Sound or Bluetooth panels in Control
// Centre — those are custom panels, not menus. These views get most of the way
// there while keeping NSMenu's keyboard handling, dismissal and accessibility.

enum Style {
    static let rowHeight: CGFloat = 32
    static let quickRowHeight: CGFloat = 46
    static let quickBadge: CGFloat = 28
    static let qualityRowHeight: CGFloat = 36
    static let iconButton: CGFloat = 28
    static let headerHeight: CGFloat = 24
    static let badge: CGFloat = 22
    static let inset: CGFloat = 14
    static let highlightInset: CGFloat = 6
    static let gap: CGFloat = 9
    static let chevron: CGFloat = 18
    static let disc: CGFloat = 26
    static let quickSwitchHeight: CGFloat = 32
    static let cornerRadius: CGFloat = 8
    static let minWidth: CGFloat = 270
    static let maxWidth: CGFloat = 340

    static var font: NSFont { .menuFont(ofSize: 0) }
    static var subtitleFont: NSFont { .systemFont(ofSize: NSFont.smallSystemFontSize) }

    /// A row led by the large badge, as the quick switch is.
    static func badgedWidth(_ text: CGFloat) -> CGFloat {
        min(maxWidth, inset + quickBadge + gap + text + inset)
    }

    /// Control Centre lightens a hovered row with a translucent wash so the
    /// blur behind still shows. Sampling a native panel: background #787878,
    /// hovered #8C8C8C — about +20/255, i.e. white at ~0.14.
    ///
    /// Not `unemphasizedSelectedContentBackgroundColor`: that is the opaque
    /// list-selection grey (rgb 70,70,70 in dark), which paints over the
    /// translucency and reads far darker than the row it highlights.
    static let hover = NSColor(name: "MicPinPlusHover") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.14)
            : NSColor.black.withAlphaComponent(0.08)
    }

    /// A passing choice, against the accent colour of a lasting one. Not green,
    /// orange or red, which already speak of quality.
    static let passing = NSColor(name: "MicPinPlusPassing") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.75, green: 0.36, blue: 0.95, alpha: 1)
            : NSColor(srgbRed: 0.64, green: 0.23, blue: 0.85, alpha: 1)
    }

    static func textWidth(_ text: String, font: NSFont = Style.font) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Room for the widest label beside a badge, within limits: longer device
    /// names are truncated rather than stretching the menu.
    static func menuWidth(_ labels: [String], hasPins: Bool) -> CGFloat {
        let widest = labels.map { textWidth($0) }.max() ?? 0
        let needed = inset + badge + gap + widest + (hasPins ? disc : 0) + chevron + inset

        return min(maxWidth, max(minWidth, needed))
    }
}

/// Draws the rounded selection fill NSMenu would normally draw for us.
///
/// A custom view has to track the mouse itself: NSMenu updates the item's
/// isHighlighted but never asks the view to redraw, so relying on that alone
/// leaves rows that never light up.
class HighlightingRowView: NSView {
    var isEnabledRow = true
    private(set) var isHovered = false

    /// Lets the renderer draw the pointed-at look.
    var looksPointedAt = false

    var washRect: NSRect {
        bounds.insetBy(dx: Style.highlightInset, dy: 1)
    }

    // .inVisibleRect keeps the area in sync with bounds by itself. Installing it
    // on move-to-window matters: updateTrackingAreas() is never called for a
    // view whose frame is set manually, which leaves rows that never light up.
    //
    // A turn later, once the menu has placed its rows: one that is redone under
    // a still pointer gets no mouseEntered and has to look for itself.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        afterThisEvent { [weak self] in self?.startTracking() }
    }

    private func startTracking() {
        guard let window, trackingAreas.isEmpty else {
            return
        }

        var options: NSTrackingArea.Options = [.mouseEnteredAndExited, .activeAlways, .inVisibleRect]

        if bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
            options.insert(.assumeInside)
            isHovered = true
            needsDisplay = true
        }

        addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isHighlightedRow else {
            return
        }

        // Control Centre highlights with a quiet translucent wash, not the
        // accent colour, and leaves the row's own colours alone.
        Style.hover.setFill()
        NSBezierPath(roundedRect: washRect, xRadius: Style.cornerRadius, yRadius: Style.cornerRadius).fill()
    }

    var isHighlightedRow: Bool {
        isEnabledRow && (looksPointedAt || isHovered || enclosingMenuItem?.isHighlighted == true)
    }

    override func mouseUp(with event: NSEvent) {
        activate()
    }

    /// Closes the menu and runs the item, as a normal menu item would.
    func activate() {
        guard isEnabledRow, let item = enclosingMenuItem as? ClosureItem, let menu = item.menu else {
            return
        }

        menu.cancelTracking()

        // Fire after the menu has torn down, matching normal item behaviour.
        DispatchQueue.main.async(execute: item.run)
    }

    /// Runs the item and leaves the menu open, so the result can be seen in it.
    func activateInPlace() {
        guard isEnabledRow, let item = enclosingMenuItem as? ClosureItem else {
            return
        }

        afterThisEvent(item.run)
    }
}

/// Draws one line, vertically centred on `midY`, truncated at `maxWidth`.
func drawLabel(_ title: String, x: CGFloat, midY: CGFloat, maxWidth: CGFloat,
               colour: NSColor, font: NSFont = Style.font) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingTail

    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: colour,
        .paragraphStyle: paragraph,
    ]
    let height = ceil((title as NSString).size(withAttributes: attributes).height)
    (title as NSString).draw(in: NSRect(x: x, y: midY - height / 2, width: max(0, maxWidth), height: height),
                             withAttributes: attributes)
}

/// A symbol in one colour, centred on a point.
func drawSymbol(_ name: String, at centre: NSPoint, size pointSize: CGFloat, colour: NSColor,
                turnedBy degrees: CGFloat = 0) {
    // paletteColors, not colour.set() — a template image drawn directly
    // ignores the current fill colour and comes out black.
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [colour]))

    // "mic" is the fallback because the transport-specific names are newer
    // than the macOS 13 floor; without it an unavailable symbol would leave
    // a silently empty badge on an older release.
    let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        ?? NSImage(systemSymbolName: "mic", accessibilityDescription: nil)

    guard let symbol = symbol?.withSymbolConfiguration(config) else {
        return
    }

    let size = symbol.size

    NSGraphicsContext.saveGraphicsState()
    let transform = NSAffineTransform()
    transform.translateX(by: centre.x, yBy: centre.y)
    transform.rotate(byDegrees: degrees)
    transform.concat()
    symbol.draw(in: NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
    NSGraphicsContext.restoreGraphicsState()
}

final class SectionHeaderView: NSView {
    private let title: String
    private let font: NSFont

    init(title: String, width: CGFloat,
         font: NSFont = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)) {
        self.title = title
        self.font = font
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.headerHeight))

        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        drawLabel(title, x: Style.inset, midY: bounds.midY - 1, maxWidth: bounds.width - 2 * Style.inset,
                  colour: .secondaryLabelColor, font: font)
    }
}

final class DeviceRowView: HighlightingRowView {
    enum Use {
        case none, active
        /// In use for now, by a passing choice.
        case passing
    }

    private let title: String
    private let symbolName: String
    private let use: Use
    private let hasSubmenu: Bool
    let pin: PinButtonView?

    init(title: String, symbolName: String, use: Use, isAvailable: Bool, hasSubmenu: Bool,
         pin: PinButtonView?, width: CGFloat) {
        self.title = title
        self.symbolName = symbolName
        self.use = use
        self.hasSubmenu = hasSubmenu
        self.pin = pin

        // Must be the menu-wide width, not this row's own text width, or the
        // highlight stops short of the edge and every row is a different size.
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight))
        isEnabledRow = isAvailable
        toolTip = title

        if let pin {
            pin.setFrameOrigin(NSPoint(x: width - Style.inset - Style.chevron - pin.frame.width + 2,
                                       y: (bounds.height - pin.frame.height) / 2))
            addSubview(pin)
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(title)
        setAccessibilityValue(use == .none ? L10n.notInUse : L10n.inUse)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let badgeRect = NSRect(x: Style.inset, y: (bounds.height - Style.badge) / 2,
                               width: Style.badge, height: Style.badge)

        // A filled badge marks the active device, as the Sound panel does. The
        // hover wash is grey, so these need no inverted variant.
        switch use {
        case .none: NSColor.quaternaryLabelColor.setFill()
        case .active: NSColor.controlAccentColor.setFill()
        case .passing: Style.passing.setFill()
        }

        NSBezierPath(ovalIn: badgeRect).fill()
        drawSymbol(symbolName, at: NSPoint(x: badgeRect.midX, y: badgeRect.midY), size: 11,
                   colour: use == .none ? .secondaryLabelColor : .white)

        let x = badgeRect.maxX + Style.gap
        let end = pin?.frame.minX ?? bounds.width - Style.inset - (hasSubmenu ? Style.chevron : 0)
        drawLabel(title, x: x, midY: bounds.midY, maxWidth: end - x,
                  colour: isEnabledRow ? .labelColor : .disabledControlTextColor)

        if hasSubmenu {
            drawSymbol("chevron.right", at: NSPoint(x: bounds.width - Style.inset - 4, y: bounds.midY),
                       size: 10, colour: .secondaryLabelColor)
        }
    }

    // The pin of a mic that is not pinned only shows while its row is lit.
    override var needsDisplay: Bool {
        didSet { pin?.needsDisplay = true }
    }

    // The chevron only opens the submenu; choosing is the rest of the row.
    override func mouseUp(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x

        guard !hasSubmenu || x < bounds.width - Style.inset - Style.chevron else {
            return
        }

        activateInPlace()
    }
}

/// The heading of the mic list and, on its right, the quick switch.
final class QuickSwitchRowView: HighlightingRowView {
    private let row: QuickRow
    private let turn: Turn?
    private var timer: Timer?

    init(_ row: QuickRow, shortcut: String?, turn: Turn?, width: CGFloat) {
        self.row = row
        self.turn = turn
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.quickSwitchHeight))
        isEnabledRow = row.isEnabled
        toolTip = L10n.quickSwitchHint(shortcut)

        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(row.accessibilityLabel)
        setAccessibilityEnabled(row.isEnabled)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        timer?.invalidate()
        timer = nil

        guard window != nil, turn?.angle(at: Date()) != nil else {
            return
        }

        // .common, or it would stand still while the menu is open.
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            self?.needsDisplay = true

            if self?.turn?.angle(at: Date()) == nil {
                timer.invalidate()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // A row with nothing to offer still explains itself under the pointer.
        let isPointedAt = looksPointedAt || isHovered || isHighlightedRow
        let disc = NSRect(x: bounds.width - Style.inset - Style.disc + 5, y: (bounds.height - Style.disc) / 2,
                          width: Style.disc, height: Style.disc)

        drawLabel(isPointedAt ? row.action ?? row.title : row.title, x: Style.inset, midY: bounds.midY,
                  maxWidth: disc.minX - Style.gap - Style.inset,
                  colour: isPointedAt ? .labelColor : .secondaryLabelColor,
                  font: .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold))

        let isLit = isPointedAt && row.isEnabled
        let fill: NSColor = row.isOn ? Style.passing
            : isLit ? Style.passing.withAlphaComponent(0.2) : .quaternaryLabelColor
        fill.setFill()
        NSBezierPath(ovalIn: disc).fill()

        let angle = turn?.angle(at: Date())
        let isReturn = row.isOn && isLit && angle == nil
        let colour: NSColor = !row.isEnabled ? .tertiaryLabelColor
            : row.isOn ? .white : isLit ? Style.passing : .labelColor
        drawSymbol(isReturn ? "arrow.uturn.backward" : "arrow.left.arrow.right",
                   at: NSPoint(x: disc.midX, y: disc.midY), size: 11, colour: colour, turnedBy: angle ?? 0)
    }

    override func mouseUp(with event: NSEvent) {
        activateInPlace()
    }
}

/// The headset's sound quality: the wave, the word for it and the rate. Clickable
/// only when stuck.
final class QualityRowView: HighlightingRowView {
    private let row: QualityRow

    init(_ row: QualityRow, width: CGFloat) {
        self.row = row
        let height = row.subtitle == nil ? Style.qualityRowHeight : Style.quickRowHeight
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        isEnabledRow = row.isEnabled

        setAccessibilityElement(true)
        setAccessibilityRole(row.isEnabled ? .menuItem : .staticText)
        setAccessibilityLabel(row.accessibilityLabel)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let badge = NSRect(x: Style.inset, y: (bounds.height - Style.quickBadge) / 2,
                           width: Style.quickBadge, height: Style.quickBadge)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(ovalIn: badge).fill()

        if let quality = row.quality {
            drawWave(centredOn: NSPoint(x: badge.midX, y: badge.midY), openness: quality.openness,
                     colour: quality.colour)
        } else {
            drawSymbol("arrow.triangle.2.circlepath", at: NSPoint(x: badge.midX, y: badge.midY), size: 12,
                       colour: .secondaryLabelColor)
        }

        let x = badge.maxX + Style.gap
        let available = bounds.width - x - Style.inset
        let rateWidth = row.rate.map { Style.textWidth($0) } ?? 0
        let titleY = bounds.midY + (row.subtitle == nil ? 0 : 8)
        let title = isHighlightedRow ? row.action ?? row.title : row.title

        drawLabel(title, x: x, midY: titleY,
                  maxWidth: available - (row.rate == nil ? 0 : rateWidth + Style.gap),
                  colour: row.quality == nil ? .secondaryLabelColor : .labelColor)

        if let rate = row.rate {
            drawLabel(rate, x: bounds.width - Style.inset - rateWidth, midY: titleY, maxWidth: rateWidth,
                      colour: .secondaryLabelColor)
        }

        if let subtitle = row.subtitle {
            drawLabel(subtitle, x: x, midY: bounds.midY - 9, maxWidth: available,
                      colour: .secondaryLabelColor, font: Style.subtitleFont)
        }
    }
}

// Never the only signal: the words are always beside the wave.
private extension SoundQuality {
    var colour: NSColor {
        switch self {
        case .full: return .systemGreen
        case .reduced: return .systemOrange
        case .call: return .systemRed
        }
    }
}

/// A plain label row, aligned with the section headers rather than at NSMenu's
/// wider default text inset, so the whole menu shares one left edge.
final class ActionRowView: HighlightingRowView {
    private let title: String
    private let shortcut: String?

    init(title: String, shortcut: String? = nil, width: CGFloat) {
        self.title = title
        self.shortcut = shortcut
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight))

        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let shortcutWidth = shortcut.map { Style.textWidth($0) + Style.gap } ?? 0
        drawLabel(title, x: Style.inset, midY: bounds.midY,
                  maxWidth: bounds.width - 2 * Style.inset - shortcutWidth, colour: .labelColor)

        if let shortcut {
            let width = Style.textWidth(shortcut)
            drawLabel(shortcut, x: bounds.width - Style.inset - width, midY: bounds.midY,
                      maxWidth: width, colour: .secondaryLabelColor)
        }
    }
}

/// The input volume of the mic in use, and the button to try it. Dragging keeps
/// the menu open.
final class VolumeRowView: NSView {
    private let onChange: (Float) -> Void
    private let slider = NSSlider()
    private let hasVolume: Bool
    let button: DiscButtonView

    private var textX: CGFloat { Style.inset + Style.quickBadge + Style.gap }

    /// Without a volume, the row says that it cannot be changed.
    init(volume: Float?, button: DiscButtonView, width: CGFloat, onChange: @escaping (Float) -> Void) {
        self.onChange = onChange
        self.button = button
        hasVolume = volume != nil
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight))

        button.setFrameOrigin(NSPoint(x: width - Style.inset - Style.disc + 5,
                                      y: (bounds.height - Style.disc) / 2))
        addSubview(button)

        guard let volume else {
            return
        }

        slider.minValue = 0
        slider.maxValue = 1
        slider.doubleValue = Double(volume)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(moved)
        slider.frame = NSRect(x: textX, y: (bounds.height - 20) / 2,
                              width: button.frame.minX - Style.gap - textX, height: 20)
        slider.setAccessibilityLabel(L10n.inputVolume)
        addSubview(slider)
        describe()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        drawSymbol("mic.fill", at: NSPoint(x: Style.inset + Style.quickBadge / 2, y: bounds.midY), size: 13,
                   colour: .secondaryLabelColor)

        if !hasVolume {
            drawLabel(L10n.volumeUnsupported, x: textX, midY: bounds.midY,
                      maxWidth: button.frame.minX - Style.gap - textX, colour: .secondaryLabelColor,
                      font: Style.subtitleFont)
        }
    }

    private func describe() {
        let percent = "\(Int((slider.doubleValue * 100).rounded()))%"
        slider.setAccessibilityValueDescription(percent)
        slider.toolTip = "\(L10n.inputVolume): \(percent)"
    }

    @objc private func moved() {
        describe()
        onChange(slider.floatValue)
    }
}

/// The level of the mic while it is being tried.
final class MeterRowView: NSView {
    private static let cells = 24
    private let feed: LevelFeed

    init(_ feed: LevelFeed, width: CGFloat) {
        self.feed = feed
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 32))
        feed.changed = { [weak self] in self?.show() }

        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        show()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func show() {
        setAccessibilityLabel("\(L10n.hearingYourself). \(L10n.verdict(feed.meter.verdict))")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let x = Style.inset + Style.quickBadge + Style.gap
        let width = bounds.width - Style.inset - x
        let gap: CGFloat = 2
        let cell = (width - gap * CGFloat(Self.cells - 1)) / CGFloat(Self.cells)

        for index in 0..<Self.cells {
            let isLit = Double(index) / Double(Self.cells) < feed.meter.fill
            let colour: NSColor = !isLit ? .quaternaryLabelColor
                : index < 17 ? .systemGreen : index < 21 ? .systemOrange : .systemRed
            colour.setFill()
            NSBezierPath(roundedRect: NSRect(x: x + CGFloat(index) * (cell + gap), y: bounds.height - 9,
                                             width: cell, height: 6), xRadius: 2, yRadius: 2).fill()
        }

        let verdict = L10n.verdict(feed.meter.verdict)
        let verdictWidth = Style.textWidth(verdict, font: Style.subtitleFont)
        drawLabel(L10n.hearingYourself, x: x, midY: 12, maxWidth: width - verdictWidth - Style.gap,
                  colour: .secondaryLabelColor, font: Style.subtitleFont)
        drawLabel(verdict, x: x + width - verdictWidth, midY: 12, maxWidth: verdictWidth,
                  colour: .secondaryLabelColor, font: Style.subtitleFont)
    }
}

/// The on switch and the buttons. Unlike a normal menu item, the switch does
/// not dismiss the menu, so the state change is actually visible.
final class FooterRowView: HighlightingRowView {
    private let onToggle: (Bool) -> Void
    private let toggle = NSSwitch()
    let buttons: [IconButtonView]

    init(isOn: Bool, buttons: [IconButtonView], width: CGFloat, onToggle: @escaping (Bool) -> Void) {
        self.onToggle = onToggle
        self.buttons = buttons
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight + 4))

        toggle.controlSize = .small
        toggle.state = isOn ? .on : .off
        toggle.target = self
        toggle.action = #selector(switched)
        toggle.setAccessibilityLabel(L10n.appEnabled)
        toggle.sizeToFit()
        // The frame has room around the drawn switch; the drawing is what lines up.
        toggle.setFrameOrigin(NSPoint(x: Style.inset - toggle.alignmentRectInsets.left,
                                      y: (bounds.height - toggle.frame.height) / 2))
        addSubview(toggle)

        var x = width - Style.highlightInset - CGFloat(buttons.count) * Style.iconButton

        for button in buttons {
            button.setFrameOrigin(NSPoint(x: x, y: (bounds.height - Style.iconButton) / 2))
            addSubview(button)
            x += Style.iconButton
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var labelX: CGFloat { toggle.frame.maxX + Style.gap }

    // Only the switch's side lights up: it is what Return acts on.
    override var washRect: NSRect {
        let end = labelX + Style.textWidth(L10n.activeShort) + 8

        return NSRect(x: Style.highlightInset, y: 2, width: end - Style.highlightInset, height: bounds.height - 4)
    }

    override var isHighlightedRow: Bool {
        super.isHighlightedRow && !buttons.contains { $0.isHighlightedRow }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        drawLabel(L10n.activeShort, x: labelX, midY: bounds.midY,
                  maxWidth: (buttons.first?.frame.minX ?? bounds.width) - labelX, colour: .labelColor)
    }

    override func mouseUp(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x

        // A near miss between two buttons must not flip the switch.
        if x < (buttons.first?.frame.minX ?? bounds.width) - Style.gap {
            flip()
        }
    }

    /// Return, Space and a click on the switch's side end up here.
    func flip() {
        toggle.state = toggle.state == .on ? .off : .on
        switched()
    }

    // Deliberately no cancelTracking(): a toggle should show its new state.
    @objc private func switched() {
        onToggle(toggle.state == .on)
    }
}

/// An icon with a hover wash, a tooltip and a button's accessibility.
final class IconButtonView: HighlightingRowView {
    private let symbolName: String
    private let run: () -> Void

    init(symbolName: String, label: String, run: @escaping () -> Void) {
        self.symbolName = symbolName
        self.run = run
        super.init(frame: NSRect(x: 0, y: 0, width: Style.iconButton, height: Style.iconButton))
        toolTip = label

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var washRect: NSRect { bounds }

    // The menu item's highlight belongs to the whole row, not to one button.
    override var isHighlightedRow: Bool { looksPointedAt || isHovered }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        drawSymbol(symbolName, at: NSPoint(x: bounds.midX, y: bounds.midY), size: 13, colour: .labelColor)
    }

    // The row's own wash gives way while a button has the pointer.
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        superview?.needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        superview?.needsDisplay = true
    }

    /// Closes the menu and then runs, as a normal menu item would.
    override func activate() {
        enclosingMenuItem?.menu?.cancelTracking()
        DispatchQueue.main.async(execute: run)
    }

    override func accessibilityPerformPress() -> Bool {
        activate()
        return true
    }
}

/// Runs once the current event is dealt with, also while a menu is open. Not the
/// main queue: it stands still if the menu was opened from one of its blocks.
func afterThisEvent(_ run: @escaping () -> Void) {
    RunLoop.main.perform(inModes: [.common], block: run)
}

/// A button inside a row whose result shows in the menu, so it stays open.
class InPlaceButtonView: HighlightingRowView {
    private let run: () -> Void

    init(label: String, run: @escaping () -> Void) {
        self.run = run
        super.init(frame: NSRect(x: 0, y: 0, width: Style.disc, height: Style.disc))
        toolTip = label

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var washRect: NSRect { bounds }

    // The menu item's highlight belongs to the whole row, not to one button.
    override var isHighlightedRow: Bool { isEnabledRow && (looksPointedAt || isHovered) }

    override func activate() {
        guard isEnabledRow else {
            return
        }

        afterThisEvent(run)
    }

    override func accessibilityPerformPress() -> Bool {
        activate()
        return isEnabledRow
    }
}

/// Pins the mic to the headset in use. The pin of the mic that has it turns into
/// an x under the pointer; the others only show theirs while their row is lit.
final class PinButtonView: InPlaceButtonView {
    private let isPinned: Bool

    init(isPinned: Bool, label: String, run: @escaping () -> Void) {
        self.isPinned = isPinned
        super.init(label: label, run: run)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let centre = NSPoint(x: bounds.midX, y: bounds.midY)

        if isPinned {
            drawSymbol(isHighlightedRow ? "xmark" : "pin.fill", at: centre, size: 11,
                       colour: isHighlightedRow ? .labelColor : .controlAccentColor)
        } else if isHighlightedRow || (superview as? HighlightingRowView)?.isHighlightedRow == true {
            drawSymbol("pin", at: centre, size: 11, colour: .secondaryLabelColor)
        }
    }
}

/// A round button that stays lit while what it started goes on.
final class DiscButtonView: InPlaceButtonView {
    private let symbolName: String
    private let isOn: Bool

    init(symbolName: String, label: String, isOn: Bool, isEnabled: Bool, run: @escaping () -> Void) {
        self.symbolName = symbolName
        self.isOn = isOn
        super.init(label: label, run: run)
        isEnabledRow = isEnabled
        setAccessibilityEnabled(isEnabled)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        (isOn ? NSColor.controlAccentColor : .quaternaryLabelColor).setFill()
        NSBezierPath(ovalIn: bounds).fill()

        if isHighlightedRow {
            Style.hover.setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }

        drawSymbol(symbolName, at: NSPoint(x: bounds.midX, y: bounds.midY), size: isOn ? 10 : 12,
                   colour: isOn ? .white : isEnabledRow ? .labelColor : .tertiaryLabelColor)
    }
}
