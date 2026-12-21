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
}

struct MenuActions {
    var quickSwitch: () -> Void = {}
    var returnToAutomatic: () -> Void = {}
    var choose: (Mic) -> Void = { _ in }
    var useForHour: (Mic) -> Void = { _ in }
    var useUntilDisconnect: (Mic) -> Void = { _ in }
    var setListState: (MicListState, Mic) -> Void = { _, _ in }
    var deleteRule: (Output) -> Void = { _ in }
    var quitOriginal: () -> Void = {}
    var setEnabled: (Bool) -> Void = { _ in }
    var openSettings: () -> Void = {}
    var openSoundSettings: () -> Void = {}
    var quit: () -> Void = {}
    var setVolume: (Float, Mic) -> Void = { _, _ in }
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
    var labels = [L10n.appEnabled, L10n.appSettings, L10n.soundSettings, L10n.quit]
    labels += model.devices.map(\.name) + [absent].compactMap { $0 }
    labels += headset.map { [L10n.deleteRule($0.name)] } ?? []

    let quick = QuickRow(state)
    let quickWidth = Style.quickWidth([quick.title, quick.action].compactMap { $0 }, shortcut: model.shortcut)
    let width = max(Style.menuWidth(labels), quickWidth)

    // The mic being held; while paused, the one that would be.
    let active = (state.isPaused ? automatic(state) : decide(state)).mic ?? state.currentMic

    let quickItem = ClosureItem(quick.accessibilityLabel, run: actions.quickSwitch)
    quickItem.isEnabled = quick.isEnabled
    quickItem.view = QuickSwitchRowView(quick, shortcut: model.shortcut, width: width)

    var items: [NSMenuItem] = [quickItem]

    if let override = state.override {
        items.append(actionItem(L10n.returnToAutomatic, width: width,
                                shortcut: L10n.remaining(override.kind, now: state.now),
                                run: actions.returnToAutomatic))
    }

    if let current = state.currentMic {
        items.append(volumeItem(current, volume: model.volume, width: width, actions: actions))
    }

    items.append(.separator())
    items.append(viewItem(SectionHeaderView(title: header, width: width)))

    for device in model.devices {
        items.append(deviceItem(device, isActive: device.uid == active?.uid, state: state,
                                width: width, actions: actions))
    }

    if model.devices.isEmpty {
        items.append(viewItem(SectionHeaderView(title: L10n.noInputDevices, width: width)))
    }

    if let absent {
        let item = ClosureItem(absent) {}
        item.isEnabled = false
        item.view = DeviceRowView(title: absent, symbolName: "mic", isActive: false,
                                  isAvailable: false, hasSubmenu: false, width: width)
        items.append(item)
    }

    if let headset, state.rule != nil {
        items.append(actionItem(L10n.deleteRule(headset.name), width: width) {
            actions.deleteRule(headset)
        })
    }

    if model.isOriginalRunning {
        items.append(.separator())
        items.append(actionItem(L10n.quitOriginal, width: width, run: actions.quitOriginal))
    }

    items.append(.separator())

    let toggle = ToggleRowView(title: L10n.appEnabled, isOn: !state.isPaused, width: width,
                               onToggle: actions.setEnabled)
    // The action exists for Return and Space; a mouse click is handled by the
    // view itself and never routed here, so it cannot double-fire.
    let toggleItem = ClosureItem(L10n.appEnabled) { [weak toggle] in toggle?.flip() }
    toggleItem.view = toggle
    items.append(toggleItem)

    items.append(actionItem(L10n.appSettings, width: width, run: actions.openSettings))
    items.append(actionItem(L10n.soundSettings, width: width, run: actions.openSoundSettings))
    items.append(actionItem(L10n.quit, width: width, keyEquivalent: "q", shortcut: "⌘Q",
                            run: actions.quit))

    return items
}

private func viewItem(_ view: NSView) -> NSMenuItem {
    let item = NSMenuItem()
    item.isEnabled = false
    item.view = view

    return item
}

private func volumeItem(_ mic: Mic, volume: Float?, width: CGFloat, actions: MenuActions) -> NSMenuItem {
    guard let volume else {
        return viewItem(SectionHeaderView(title: L10n.volumeUnsupported, width: width,
                                          font: Style.subtitleFont))
    }

    let item = NSMenuItem()
    item.view = VolumeRowView(volume: volume, width: width) { actions.setVolume($0, mic) }

    return item
}

private func actionItem(_ title: String, width: CGFloat, keyEquivalent: String = "",
                        shortcut: String? = nil, run: @escaping () -> Void) -> NSMenuItem {
    let item = ClosureItem(title, keyEquivalent: keyEquivalent, run: run)
    item.view = ActionRowView(title: title, shortcut: shortcut, width: width)

    return item
}

private func deviceItem(_ device: AudioDevice, isActive: Bool, state: State, width: CGFloat,
                        actions: MenuActions) -> NSMenuItem {
    let mic = device.mic
    let item = ClosureItem(device.name) { actions.choose(mic) }
    item.view = DeviceRowView(title: device.name, symbolName: device.symbolName, isActive: isActive,
                              isAvailable: true, hasSubmenu: true, width: width)

    let submenu = NSMenu()
    submenu.autoenablesItems = false

    let headset = state.output.flatMap { $0.isInternalSpeaker ? nil : $0 }
    let use = headset.map { L10n.alwaysUseWith($0.name) } ?? L10n.useAsPreferred
    submenu.addItem(ClosureItem(use) { actions.choose(mic) })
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

/// What the quick-switch row says, at rest and when pointed at.
struct QuickRow {
    let title: String
    let subtitle: String
    /// Shown in place of the title on hover or keyboard highlight.
    let action: String?
    let isEnabled: Bool

    init(_ state: State) {
        let target = quickSwitchTarget(state)

        title = state.currentMic?.name ?? L10n.unknownMic
        subtitle = L10n.reason(decide(state).reason)
        isEnabled = target != nil

        switch target {
        case .switchTo(let mic):
            action = L10n.switchTo(mic.name)
        case .backTo(let mic):
            action = mic.map { L10n.backTo($0.name) } ?? L10n.returnToAutomatic
        case nil:
            action = state.isPaused ? nil : L10n.noOtherMic
        }
    }

    var accessibilityLabel: String {
        [action, L10n.currently(title, subtitle)].compactMap { $0 }.joined(separator: ". ")
    }
}

// MARK: - Status icon

func statusImage(_ state: State) -> NSImage? {
    let symbol: String

    if state.isPaused {
        symbol = "mic.slash.fill"
    } else if state.isWantedMicMissing {
        symbol = "mic.fill.badge.xmark"
    } else if decide(state).mic == nil {
        symbol = "mic"
    } else {
        symbol = "mic.fill"
    }

    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MicPin+")
        ?? NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "MicPin+")

    guard let image, !state.isPaused, state.overrideMic != nil else {
        image?.isTemplate = true
        return image
    }

    // A dot in the corner says the choice is a passing one.
    let size = NSSize(width: image.size.width + 4, height: image.size.height)
    let dotted = NSImage(size: size, flipped: false) { _ in
        image.draw(in: NSRect(origin: .zero, size: image.size))

        let dot = NSRect(x: size.width - 6, y: 0, width: 6, height: 6)
        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.black.setFill()
        NSBezierPath(ovalIn: dot).fill()

        return true
    }
    dotted.isTemplate = true
    dotted.accessibilityDescription = "MicPin+"

    return dotted
}

// MARK: - Menu row views

// A stock NSMenu cannot look like the Sound or Bluetooth panels in Control
// Centre — those are custom panels, not menus. These views get most of the way
// there while keeping NSMenu's keyboard handling, dismissal and accessibility.

enum Style {
    static let rowHeight: CGFloat = 32
    static let quickRowHeight: CGFloat = 46
    static let quickBadge: CGFloat = 28
    static let headerHeight: CGFloat = 24
    static let badge: CGFloat = 22
    static let inset: CGFloat = 14
    static let highlightInset: CGFloat = 6
    static let gap: CGFloat = 9
    static let chevron: CGFloat = 18
    static let cornerRadius: CGFloat = 8
    static let minWidth: CGFloat = 270
    static let maxWidth: CGFloat = 340

    static var font: NSFont { .menuFont(ofSize: 0) }
    static var subtitleFont: NSFont { .systemFont(ofSize: NSFont.smallSystemFontSize) }

    static func quickWidth(_ titles: [String], shortcut: String?) -> CGFloat {
        let text = titles.map { textWidth($0) }.max() ?? 0
        let trailing = shortcut.map { textWidth($0) + gap } ?? 0

        return min(maxWidth, inset + quickBadge + gap + text + trailing + inset)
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

    static func textWidth(_ text: String, font: NSFont = Style.font) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Room for the widest label beside a badge, within limits: longer device
    /// names are truncated rather than stretching the menu.
    static func menuWidth(_ labels: [String]) -> CGFloat {
        let widest = labels.map { textWidth($0) }.max() ?? 0
        let needed = inset + badge + gap + widest + chevron + inset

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

    // .inVisibleRect keeps the area in sync with bounds by itself. Installing it
    // on move-to-window matters: updateTrackingAreas() is never called for a
    // view whose frame is set manually, which leaves rows that never light up.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        guard trackingAreas.isEmpty else {
            return
        }

        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self,
                                       userInfo: nil))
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
        let rect = bounds.insetBy(dx: Style.highlightInset, dy: 1)
        Style.hover.setFill()
        NSBezierPath(roundedRect: rect, xRadius: Style.cornerRadius, yRadius: Style.cornerRadius).fill()
    }

    var isHighlightedRow: Bool {
        isEnabledRow && (isHovered || enclosingMenuItem?.isHighlighted == true)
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
func drawSymbol(_ name: String, at centre: NSPoint, size pointSize: CGFloat, colour: NSColor) {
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
    symbol.draw(in: NSRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2,
                           width: size.width, height: size.height))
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
    private let title: String
    private let symbolName: String
    private let isActive: Bool
    private let hasSubmenu: Bool

    init(title: String, symbolName: String, isActive: Bool, isAvailable: Bool, hasSubmenu: Bool,
         width: CGFloat) {
        self.title = title
        self.symbolName = symbolName
        self.isActive = isActive
        self.hasSubmenu = hasSubmenu

        // Must be the menu-wide width, not this row's own text width, or the
        // highlight stops short of the edge and every row is a different size.
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight))
        isEnabledRow = isAvailable
        toolTip = title

        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(title)
        setAccessibilityValue(isActive ? L10n.inUse : L10n.notInUse)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let badgeRect = NSRect(x: Style.inset, y: (bounds.height - Style.badge) / 2,
                               width: Style.badge, height: Style.badge)

        // Filled accent badge marks the active device, as the Sound panel does.
        // The hover wash is grey, so these need no inverted variant.
        (isActive ? NSColor.controlAccentColor : NSColor.quaternaryLabelColor).setFill()
        NSBezierPath(ovalIn: badgeRect).fill()
        drawSymbol(symbolName, at: NSPoint(x: badgeRect.midX, y: badgeRect.midY), size: 11,
                   colour: isActive ? .white : .secondaryLabelColor)

        let x = badgeRect.maxX + Style.gap
        let trailing = Style.inset + (hasSubmenu ? Style.chevron : 0)
        drawLabel(title, x: x, midY: bounds.midY, maxWidth: bounds.width - x - trailing,
                  colour: isEnabledRow ? .labelColor : .disabledControlTextColor)

        if hasSubmenu {
            drawSymbol("chevron.right", at: NSPoint(x: bounds.width - Style.inset - 4, y: bounds.midY),
                       size: 10, colour: .secondaryLabelColor)
        }
    }

    // The chevron only opens the submenu; choosing is the rest of the row.
    override func mouseUp(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x

        guard !hasSubmenu || x < bounds.width - Style.inset - Style.chevron else {
            return
        }

        activate()
    }
}

/// The mic in use and why, which becomes the swap action when pointed at.
final class QuickSwitchRowView: HighlightingRowView {
    private let row: QuickRow
    private let shortcut: String?

    /// Lets the renderer draw the pointed-at look.
    var looksPointedAt = false

    init(_ row: QuickRow, shortcut: String?, width: CGFloat) {
        self.row = row
        self.shortcut = shortcut
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.quickRowHeight))
        isEnabledRow = row.isEnabled
        toolTip = row.title

        setAccessibilityElement(true)
        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(row.accessibilityLabel)
        setAccessibilityEnabled(row.isEnabled)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isHighlightedRow: Bool {
        isEnabledRow && (looksPointedAt || super.isHighlightedRow)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let badge = NSRect(x: Style.inset, y: (bounds.height - Style.quickBadge) / 2,
                           width: Style.quickBadge, height: Style.quickBadge)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(ovalIn: badge).fill()
        drawSymbol("arrow.uturn.backward", at: NSPoint(x: badge.midX, y: badge.midY), size: 12,
                   colour: row.isEnabled ? .labelColor : .tertiaryLabelColor)

        // A row with nothing to offer still explains itself under the pointer.
        let isPointedAt = looksPointedAt || isHovered || isHighlightedRow
        let title = isPointedAt ? row.action ?? row.title : row.title

        let x = badge.maxX + Style.gap
        let shortcutWidth = shortcut.map { Style.textWidth($0) } ?? 0
        let trailing = Style.inset + (shortcut == nil ? 0 : shortcutWidth + Style.gap)

        drawLabel(title, x: x, midY: bounds.midY + 8, maxWidth: bounds.width - x - trailing, colour: .labelColor)
        drawLabel(row.subtitle, x: x, midY: bounds.midY - 9, maxWidth: bounds.width - x - trailing,
                  colour: .secondaryLabelColor, font: Style.subtitleFont)

        if let shortcut {
            drawLabel(shortcut, x: bounds.width - Style.inset - shortcutWidth, midY: bounds.midY,
                      maxWidth: shortcutWidth, colour: .secondaryLabelColor)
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

/// The input volume of the mic in use. Dragging keeps the menu open.
final class VolumeRowView: NSView {
    private let onChange: (Float) -> Void
    private let slider = NSSlider()

    init(volume: Float, width: CGFloat, onChange: @escaping (Float) -> Void) {
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight))

        let x = Style.inset + Style.quickBadge + Style.gap
        slider.minValue = 0
        slider.maxValue = 1
        slider.doubleValue = Double(volume)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(moved)
        slider.frame = NSRect(x: x, y: (bounds.height - 20) / 2, width: width - x - Style.inset, height: 20)
        slider.setAccessibilityLabel(L10n.inputVolume)
        addSubview(slider)
        describe()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        drawSymbol("mic.fill", at: NSPoint(x: Style.inset + Style.quickBadge / 2, y: bounds.midY), size: 13,
                   colour: .secondaryLabelColor)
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

/// A row with a switch that, unlike a normal menu item, does not dismiss the
/// menu — so the state change is actually visible.
final class ToggleRowView: HighlightingRowView {
    private let title: String
    private let onToggle: (Bool) -> Void
    private let toggle = NSSwitch()

    init(title: String, isOn: Bool, width: CGFloat, onToggle: @escaping (Bool) -> Void) {
        self.title = title
        self.onToggle = onToggle
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight))

        toggle.controlSize = .small
        toggle.state = isOn ? .on : .off
        toggle.target = self
        toggle.action = #selector(switched)
        toggle.setAccessibilityLabel(title)
        toggle.sizeToFit()
        toggle.setFrameOrigin(NSPoint(x: width - Style.inset - toggle.frame.width,
                                      y: (bounds.height - toggle.frame.height) / 2))
        addSubview(toggle)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        drawLabel(title, x: Style.inset, midY: bounds.midY,
                  maxWidth: toggle.frame.minX - Style.inset - Style.gap, colour: .labelColor,
                  font: .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold))
    }

    override func mouseUp(with event: NSEvent) {
        flip()
    }

    /// Return, Space and a click anywhere on the row end up here.
    func flip() {
        toggle.state = toggle.state == .on ? .off : .on
        switched()
    }

    // Deliberately no cancelTracking(): a toggle should show its new state.
    @objc private func switched() {
        onToggle(toggle.state == .on)
    }
}
