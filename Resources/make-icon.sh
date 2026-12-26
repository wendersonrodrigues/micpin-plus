#!/bin/bash
set -euo pipefail

# Regenerates MicPinPlus.icns and icon.png from icon.svg, and the smallest sizes
# from icon-small.svg, which has fewer bars.
#
# Both are committed so a normal build needs no extra step; only run this after
# editing either of them. Needs nothing beyond macOS, which reads SVG natively.

cd "$(dirname "$0")"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

SET="$work/MicPinPlus.iconset"
mkdir "$SET"

cat > "$work/render.swift" <<'SWIFT'
import AppKit

// render <svg> <pixels> <png>
let arguments = CommandLine.arguments

guard arguments.count == 4, let pixels = Int(arguments[2]),
      let image = NSImage(contentsOfFile: arguments[1]),
      let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
      let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    exit(1)
}

NSGraphicsContext.current = context
context.imageInterpolation = .high
image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
context.flushGraphics()

guard let png = bitmap.representation(using: .png, properties: [:]) else {
    exit(1)
}

try png.write(to: URL(fileURLWithPath: arguments[3]))
SWIFT

xcrun swiftc -o "$work/render" "$work/render.swift"

render() {
    "$work/render" "${3:-icon.svg}" "$1" "$SET/$2.png"
}

render 16   icon_16x16      icon-small.svg
render 32   icon_16x16@2x   icon-small.svg
render 32   icon_32x32      icon-small.svg
render 64   icon_32x32@2x
render 128  icon_128x128
render 256  icon_128x128@2x
render 256  icon_256x256
render 512  icon_256x256@2x
render 512  icon_512x512
render 1024 icon_512x512@2x

iconutil -c icns "$SET" -o MicPinPlus.icns
"$work/render" icon.svg 512 icon.png

echo "wrote MicPinPlus.icns ($(stat -f%z MicPinPlus.icns) bytes) and icon.png"
