import AppKit

// A small panel under the menu bar that says which mic is in use and why. It
// never takes focus or clicks and makes no sound.

private final class NoticePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class Notice {
    static let brief: TimeInterval = 2
    /// For a sentence that asks the user to do something.
    static let long: TimeInterval = 6
    private static let textWidth: CGFloat = 320
    private static let margin: CGFloat = 8

    private lazy var panel: NSPanel = {
        let panel = NoticePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        return panel
    }()

    private var dismissal: DispatchWorkItem?

    /// A newer notice replaces the text and starts the time over.
    func show(_ text: String, below button: NSStatusBarButton?, for duration: TimeInterval = Notice.brief) {
        let view = Self.view(text)
        // Read first: becoming the content view resizes it to the old panel.
        let size = view.frame.size
        let anchor = button?.window
        let screen = anchor?.screen ?? NSScreen.main

        panel.contentView = view
        panel.setContentSize(size)

        if let visible = screen?.visibleFrame {
            let centre = anchor.map(\.frame.midX) ?? visible.maxX
            let x = min(max(centre - size.width / 2, visible.minX + Self.margin),
                        visible.maxX - size.width - Self.margin)
            panel.setFrameOrigin(NSPoint(x: x, y: visible.maxY - size.height - Self.margin))
        }

        let isAnimated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        panel.alphaValue = isAnimated && !panel.isVisible ? 0 : 1
        panel.orderFrontRegardless()

        if isAnimated {
            panel.animator().alphaValue = 1
        }

        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])

        dismissal?.cancel()

        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        dismissal = work
    }

    private func dismiss() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.orderOut(nil)
            return
        }

        let current = dismissal

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Unless a newer notice arrived during the fade.
            if self?.dismissal === current {
                self?.panel.orderOut(nil)
            }
        })
    }

    static func view(_ text: String) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        label.alignment = .center
        label.isSelectable = false
        label.maximumNumberOfLines = 3
        label.preferredMaxLayoutWidth = textWidth

        let fitted = label.sizeThatFits(NSSize(width: textWidth, height: .greatestFiniteMagnitude))
        let size = NSSize(width: ceil(fitted.width) + 32, height: ceil(fitted.height) + 18)
        let radius = min(size.height / 2, 18)

        let content = NSView(frame: NSRect(origin: .zero, size: size))
        label.frame = NSRect(x: 16, y: 9, width: ceil(fitted.width), height: ceil(fitted.height))
        content.addSubview(label)

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: content.frame)
            glass.cornerRadius = radius
            glass.contentView = content

            return glass
        }

        let effect = NSVisualEffectView(frame: content.frame)
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = radius
        effect.layer?.masksToBounds = true
        effect.addSubview(content)

        return effect
    }
}
