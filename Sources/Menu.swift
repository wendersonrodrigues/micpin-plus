import AppKit

// MARK: - Menu row views

// A stock NSMenu cannot look like the Sound or Bluetooth panels in Control
// Centre — those are custom panels, not menus. These views get most of the way
// there while keeping NSMenu's keyboard handling, dismissal and accessibility.

enum Style {
    static let rowHeight: CGFloat = 32
    static let badge: CGFloat = 22
    static let leftInset: CGFloat = 13
    static let gap: CGFloat = 9
    static let rightInset: CGFloat = 20
    static let cornerRadius: CGFloat = 5

    static var font: NSFont { .menuFont(ofSize: 0) }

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

    static func width(for title: String, extra: CGFloat = 0) -> CGFloat {
        let text = (title as NSString).size(withAttributes: [.font: font]).width
        return leftInset + badge + gap + ceil(text) + rightInset + extra
    }
}

/// Draws the rounded selection fill NSMenu would normally draw for us.
///
/// A custom view has to track the mouse itself: NSMenu updates the item's
/// isHighlighted but never asks the view to redraw, so relying on that alone
/// leaves rows that never light up.
class HighlightingRowView: NSView {
    var isEnabledRow = true
    private var isHovered = false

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
        let inset = NSRect(x: 5, y: 1, width: bounds.width - 10, height: bounds.height - 2)
        Style.hover.setFill()
        NSBezierPath(roundedRect: inset, xRadius: Style.cornerRadius, yRadius: Style.cornerRadius).fill()
    }

    var isHighlightedRow: Bool {
        isEnabledRow && (isHovered || enclosingMenuItem?.isHighlighted == true)
    }

    func drawLabel(_ title: String, x: CGFloat, colour: NSColor, font: NSFont = Style.font) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: colour,
        ]
        let size = (title as NSString).size(withAttributes: attributes)
        let y = (bounds.height - size.height) / 2
        (title as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
    }
}

final class SectionHeaderView: NSView {
    private let title: String

    init(title: String, width: CGFloat) {
        self.title = title
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 22))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: NSPoint(x: Style.leftInset, y: (bounds.height - size.height) / 2 - 1),
                                 withAttributes: attributes)
    }
}

final class DeviceRowView: HighlightingRowView {
    private let device: AudioDevice
    private let isPinned: Bool
    private let isAvailable: Bool

    init(device: AudioDevice, isPinned: Bool, isAvailable: Bool, width: CGFloat) {
        self.device = device
        self.isPinned = isPinned
        self.isAvailable = isAvailable

        // Must be the menu-wide width, not this row's own text width, or the
        // highlight stops short of the edge and every row is a different size.
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight))
        isEnabledRow = isAvailable

        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(device.name)
        setAccessibilityValue(isPinned ? L10n.pinned : L10n.notPinned)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let badgeRect = NSRect(x: Style.leftInset,
                               y: (bounds.height - Style.badge) / 2,
                               width: Style.badge,
                               height: Style.badge)

        // Filled accent badge marks the active device, as the Sound panel does.
        // The hover wash is grey, so these need no inverted variant.
        let badgeColour: NSColor = isPinned ? .controlAccentColor : .quaternaryLabelColor
        let glyphColour: NSColor = isPinned ? .white : .secondaryLabelColor

        badgeColour.setFill()
        NSBezierPath(ovalIn: badgeRect).fill()

        // paletteColors, not colour.set() — a template image drawn directly
        // ignores the current fill colour and comes out black.
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [glyphColour]))

        // "mic" is the fallback because the transport-specific names are newer
        // than the macOS 13 floor; without it an unavailable symbol would leave
        // a silently empty badge on an older release.
        let glyph = NSImage(systemSymbolName: device.symbolName, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "mic", accessibilityDescription: nil)

        if let glyph = glyph?.withSymbolConfiguration(config) {
            let size = glyph.size
            let origin = NSPoint(x: badgeRect.midX - size.width / 2, y: badgeRect.midY - size.height / 2)
            glyph.draw(in: NSRect(origin: origin, size: size))
        }

        let colour = isAvailable ? NSColor.labelColor : NSColor.disabledControlTextColor
        drawLabel(device.name, x: badgeRect.maxX + Style.gap, colour: colour)
    }

    override func mouseUp(with event: NSEvent) {
        guard isAvailable, let item = enclosingMenuItem, let menu = item.menu else {
            return
        }

        let index = menu.index(of: item)
        menu.cancelTracking()

        // Fire after the menu has torn down, matching normal item behaviour.
        DispatchQueue.main.async {
            menu.performActionForItem(at: index)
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

        setAccessibilityRole(.menuItem)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawLabel(title, x: Style.leftInset, colour: .labelColor)

        guard let shortcut else {
            return
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: Style.font,
            .foregroundColor: isHighlightedRow ? NSColor.selectedMenuItemTextColor : NSColor.tertiaryLabelColor,
        ]
        let size = (shortcut as NSString).size(withAttributes: attributes)
        (shortcut as NSString).draw(at: NSPoint(x: bounds.width - size.width - Style.rightInset,
                                               y: (bounds.height - size.height) / 2),
                                    withAttributes: attributes)
    }

    override func mouseUp(with event: NSEvent) {
        guard let item = enclosingMenuItem, let menu = item.menu else {
            return
        }

        let index = menu.index(of: item)
        menu.cancelTracking()
        DispatchQueue.main.async { menu.performActionForItem(at: index) }
    }
}

/// A row that reads as a switch and, unlike a normal menu item, does not
/// dismiss the menu — so the state change is actually visible.
final class ToggleRowView: HighlightingRowView {
    // Read on every draw rather than captured once: the master row doubles as
    // the status line, so flipping the switch changes its own text. Rebuilding
    // the menu instead would tear down the very view handling the click.
    private let titleProvider: () -> String
    private var isOn: Bool
    private let emphasised: Bool

    private var title: String { titleProvider() }

    /// Returns the state that actually took effect, so a failed change reverts.
    private let onToggle: (Bool) -> Bool

    private let switchSize = NSSize(width: 36, height: 21)

    init(title: @escaping () -> String, isOn: Bool, width: CGFloat, emphasised: Bool = false,
         onToggle: @escaping (Bool) -> Bool) {
        self.titleProvider = title
        self.isOn = isOn
        self.emphasised = emphasised
        self.onToggle = onToggle
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.rowHeight))

        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title())
    }

    /// Return and Space arrive as the menu item's action, not as a mouse event,
    /// so keyboard users need this path — without it the switches are
    /// mouse-only.
    func activate() {
        performToggle()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let font = emphasised
            ? NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            : Style.font
        drawLabel(title, x: Style.leftInset, colour: .labelColor, font: font)

        let track = NSRect(x: bounds.width - switchSize.width - Style.rightInset + 6,
                           y: (bounds.height - switchSize.height) / 2,
                           width: switchSize.width,
                           height: switchSize.height)

        (isOn ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor).setFill()
        NSBezierPath(roundedRect: track, xRadius: track.height / 2, yRadius: track.height / 2).fill()

        let knob = CGFloat(17)
        let knobRect = NSRect(x: isOn ? track.maxX - knob - 2 : track.minX + 2,
                              y: track.midY - knob / 2,
                              width: knob,
                              height: knob)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: knobRect).fill()
    }

    override func mouseUp(with event: NSEvent) {
        performToggle()
    }

    private func performToggle() {
        isOn = onToggle(!isOn)
        needsDisplay = true

        // Deliberately no cancelTracking(): a toggle should show its new state.
        enclosingMenuItem?.menu?.items.forEach { $0.view?.needsDisplay = true }
    }
}
