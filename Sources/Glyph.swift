import AppKit

// The app's own drawing: a sound wave with two peaks, which reads as an M. It is
// the menu bar icon and the sound quality in the menu. Drawn in code rather than
// shipped as images, so it stays sharp at any scale and every state shares one
// shape.

enum GlyphMark {
    case normal
    /// Nothing is being held: macOS decides.
    case idle
    case paused
    /// The wanted mic is not connected.
    case missing
}

extension SoundQuality {
    /// How far the wave opens: all the way for music, down to a line in a call.
    var openness: CGFloat {
        switch self {
        case .full: return 1
        case .reduced: return 0.46
        case .call: return 0
        }
    }
}

/// The menu bar icon: the wave, with a mark in the free corner above it.
/// `dotted` says the current choice is a passing one.
func statusGlyph(_ mark: GlyphMark, dotted: Bool, openness: CGFloat) -> NSImage {
    let size = NSSize(width: Wave.size.width + 4.5, height: 18)

    let image = NSImage(size: size, flipped: false) { _ in
        NSColor.black.setFill()
        NSColor.black.setStroke()

        drawWave(centredOn: NSPoint(x: Wave.size.width / 2, y: size.height / 2), openness: openness,
                 colour: .black)

        if mark == .paused {
            drawSlash()
        } else {
            drawCorner(mark, dotted: dotted, at: NSPoint(x: Wave.size.width + 1.6, y: 14.3))
        }

        return true
    }
    // A template, so the menu bar picks the colour.
    image.isTemplate = true
    image.accessibilityDescription = "MicPin+"

    return image
}

private enum Wave {
    static let heights: [CGFloat] = [3, 7.5, 14, 7.5, 3.5, 7.5, 14, 7.5, 3]
    static let bar: CGFloat = 1.2
    /// A whole number of points, so every bar falls on the pixels alike.
    static let step: CGFloat = 2
    static let size = NSSize(width: step * CGFloat(heights.count - 1) + bar, height: 14)
}

/// Nine bars that shrink together. Closed, they become one unbroken line.
func drawWave(centredOn centre: NSPoint, openness: CGFloat, colour: NSColor) {
    colour.setFill()

    let origin = centre.x - Wave.size.width / 2
    let radius = Wave.bar / 2

    guard openness > 0.02 else {
        let line = NSRect(x: origin, y: centre.y - radius, width: Wave.size.width, height: Wave.bar)
        NSBezierPath(roundedRect: line, xRadius: radius, yRadius: radius).fill()
        return
    }

    for (index, full) in Wave.heights.enumerated() {
        let height = max(Wave.bar, full * openness)
        let bar = NSRect(x: origin + CGFloat(index) * Wave.step, y: centre.y - height / 2,
                         width: Wave.bar, height: height)
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
    }
}

// MARK: - Marks

private let line: CGFloat = 1.5

/// A plus while a mic is being held, unless there is something more pressing to
/// say. A missing mic comes before a passing choice.
private func drawCorner(_ mark: GlyphMark, dotted: Bool, at corner: NSPoint) {
    if dotted && mark != .missing {
        NSBezierPath(ovalIn: NSRect(x: corner.x - 2.1, y: corner.y - 2.1, width: 4.2, height: 4.2)).fill()
        return
    }

    let cross = NSBezierPath()

    switch mark {
    case .missing:
        cross.move(to: NSPoint(x: corner.x - 1.6, y: corner.y - 1.6))
        cross.line(to: NSPoint(x: corner.x + 1.6, y: corner.y + 1.6))
        cross.move(to: NSPoint(x: corner.x - 1.6, y: corner.y + 1.6))
        cross.line(to: NSPoint(x: corner.x + 1.6, y: corner.y - 1.6))
    case .normal:
        cross.move(to: NSPoint(x: corner.x - 2, y: corner.y))
        cross.line(to: NSPoint(x: corner.x + 2, y: corner.y))
        cross.move(to: NSPoint(x: corner.x, y: corner.y - 2))
        cross.line(to: NSPoint(x: corner.x, y: corner.y + 2))
    case .idle, .paused:
        return
    }

    cross.lineWidth = line
    cross.lineCapStyle = .round
    cross.stroke()
}

private func drawSlash() {
    let slash = NSBezierPath()
    slash.move(to: NSPoint(x: 1.6, y: 2))
    slash.line(to: NSPoint(x: Wave.size.width - 1.6, y: 16))
    slash.lineCapStyle = .round

    // Cleared around first, or it would disappear into the bars.
    NSGraphicsContext.current?.compositingOperation = .clear
    slash.lineWidth = line + 2.6
    slash.stroke()
    NSGraphicsContext.current?.compositingOperation = .sourceOver
    slash.lineWidth = line
    slash.stroke()
}
