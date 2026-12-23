import AppKit

// The app's own drawings: the menu bar icon and the sound quality bars. Drawn
// in code rather than shipped as images, so they stay sharp at any scale and
// every state shares one shape.

enum GlyphMark {
    case normal
    /// Nothing is being held: macOS decides.
    case idle
    case paused
    /// The wanted mic is not connected.
    case missing
}

/// The menu bar icon: a microphone whose cradle is two arrows changing places.
/// `dotted` says the current choice is a passing one; `quality` adds the bars,
/// and nil leaves them out.
func statusGlyph(_ mark: GlyphMark, dotted: Bool, quality: SoundQuality?) -> NSImage {
    let bars = NSRect(x: 21.5, y: 3, width: 9, height: 11)
    let size = NSSize(width: quality == nil ? 19 : bars.maxX, height: 18)

    let image = NSImage(size: size, flipped: false) { _ in
        NSColor.black.setFill()
        NSColor.black.setStroke()

        drawCapsule(isOutline: mark == .idle)
        drawCradle(isPlain: mark == .paused)

        if mark == .paused {
            drawSlash()
        } else {
            drawCorner(mark, dotted: dotted)
        }

        if let quality {
            drawQualityBars(quality, in: bars, colour: .black)
        }

        return true
    }
    // A template, so the menu bar picks the colour.
    image.isTemplate = true
    image.accessibilityDescription = "MicPin+"

    return image
}

/// Three rising bars, as many filled as the quality has.
func drawQualityBars(_ quality: SoundQuality, in rect: NSRect, colour: NSColor) {
    let count = SoundQuality.full.rawValue
    let gap = rect.width * 0.17
    let width = (rect.width - gap * CGFloat(count - 1)) / CGFloat(count)

    for index in 0..<count {
        let height = rect.height * (0.4 + 0.3 * CGFloat(index))
        let bar = NSRect(x: rect.minX + CGFloat(index) * (width + gap), y: rect.minY, width: width, height: height)

        colour.withAlphaComponent(index < quality.rawValue ? 1 : 0.28).setFill()
        NSBezierPath(roundedRect: bar, xRadius: width * 0.35, yRadius: width * 0.35).fill()
    }
}

// MARK: - Parts, on an 18 pt tall canvas

private let centre = NSPoint(x: 8, y: 7.9)
private let radius: CGFloat = 6.1
private let line: CGFloat = 1.5

private func drawCapsule(isOutline: Bool) {
    let capsule = NSRect(x: centre.x - 2.7, y: 5.4, width: 5.4, height: 11.6)

    if isOutline {
        let inner = capsule.insetBy(dx: line / 2, dy: line / 2)
        let path = NSBezierPath(roundedRect: inner, xRadius: inner.width / 2, yRadius: inner.width / 2)
        path.lineWidth = line
        path.stroke()
    } else {
        NSBezierPath(roundedRect: capsule, xRadius: 2.7, yRadius: 2.7).fill()
    }
}

/// `isPlain` leaves out the arrowheads, which the slash would cut to crumbs.
private func drawCradle(isPlain: Bool) {
    guard !isPlain else {
        let arc = NSBezierPath()
        arc.move(to: NSPoint(x: centre.x - radius, y: centre.y + 1.4))
        arc.line(to: NSPoint(x: centre.x - radius, y: centre.y))
        arc.appendArc(withCenter: centre, radius: radius, startAngle: 180, endAngle: 360)
        arc.line(to: NSPoint(x: centre.x + radius, y: centre.y + 1.4))
        strokeRounded(arc)
        return
    }

    // Down the left side and along the bottom.
    let left = NSBezierPath()
    left.move(to: NSPoint(x: centre.x - radius, y: centre.y + 1.4))
    left.line(to: NSPoint(x: centre.x - radius, y: centre.y))
    left.appendArc(withCenter: centre, radius: radius, startAngle: 180, endAngle: 236)
    strokeRounded(left)
    fillArrowhead(tip: onCradle(268), heading: -20)

    // Up the right side.
    let right = NSBezierPath()
    right.appendArc(withCenter: centre, radius: radius, startAngle: 292, endAngle: 358)
    strokeRounded(right)
    fillArrowhead(tip: NSPoint(x: centre.x + radius, y: centre.y + 2.6), heading: 90)
}

/// A plus, unless the corner has something more pressing to say. A missing mic
/// comes before a passing choice.
private func drawCorner(_ mark: GlyphMark, dotted: Bool) {
    let corner = NSPoint(x: 15.6, y: 14.6)

    if dotted && mark != .missing {
        NSBezierPath(ovalIn: NSRect(x: corner.x - 2.4, y: corner.y - 2.4, width: 4.8, height: 4.8)).fill()
        return
    }

    let arm: CGFloat = mark == .missing ? 1.7 : 2.2
    let cross = NSBezierPath()

    if mark == .missing {
        cross.move(to: NSPoint(x: corner.x - arm, y: corner.y - arm))
        cross.line(to: NSPoint(x: corner.x + arm, y: corner.y + arm))
        cross.move(to: NSPoint(x: corner.x - arm, y: corner.y + arm))
        cross.line(to: NSPoint(x: corner.x + arm, y: corner.y - arm))
    } else {
        cross.move(to: NSPoint(x: corner.x - arm, y: corner.y))
        cross.line(to: NSPoint(x: corner.x + arm, y: corner.y))
        cross.move(to: NSPoint(x: corner.x, y: corner.y - arm))
        cross.line(to: NSPoint(x: corner.x, y: corner.y + arm))
    }

    strokeRounded(cross)
}

private func drawSlash() {
    let slash = NSBezierPath()
    slash.move(to: NSPoint(x: 1.6, y: 16.2))
    slash.line(to: NSPoint(x: 15.2, y: 1.4))
    slash.lineCapStyle = .round

    // Cleared around first, or it would disappear into the capsule.
    NSGraphicsContext.current?.compositingOperation = .clear
    slash.lineWidth = line + 2.6
    slash.stroke()
    NSGraphicsContext.current?.compositingOperation = .sourceOver
    slash.lineWidth = line
    slash.stroke()
}

private func onCradle(_ degrees: CGFloat) -> NSPoint {
    let angle = degrees * .pi / 180

    return NSPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
}

private func strokeRounded(_ path: NSBezierPath) {
    path.lineWidth = line
    path.lineCapStyle = .round
    path.stroke()
}

private func fillArrowhead(tip: NSPoint, heading degrees: CGFloat) {
    let angle = degrees * .pi / 180
    let along = NSPoint(x: cos(angle), y: sin(angle))
    let length: CGFloat = 3
    let half: CGFloat = 2.3
    let base = NSPoint(x: tip.x - along.x * length, y: tip.y - along.y * length)

    let head = NSBezierPath()
    head.move(to: tip)
    head.line(to: NSPoint(x: base.x - along.y * half, y: base.y + along.x * half))
    head.line(to: NSPoint(x: base.x + along.y * half, y: base.y - along.x * half))
    head.close()
    head.lineJoinStyle = .round
    head.fill()
}
