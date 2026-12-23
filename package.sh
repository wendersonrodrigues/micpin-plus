#!/bin/bash
set -euo pipefail

# Build the disk image attached to a GitHub release:
#
#   ./package.sh        dist/MicPinPlus-<version>.dmg and its .sha256
#
# Universal (arm64 + x86_64) and ad-hoc signed. It is not notarized, so macOS
# asks for an extra confirmation the first time; the README explains it.

cd "$(dirname "$0")"

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
name="MicPinPlus-$version.dmg"

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT

mkdir -p "$staging/image" dist
UNIVERSAL=1 ./build.sh "$staging/image/MicPin+.app"
ln -s /Applications "$staging/image/Applications"

hdiutil create -quiet -ov -volname "MicPin+ $version" -srcfolder "$staging/image" \
    -fs HFS+ -format UDZO "dist/$name"
hdiutil verify -quiet "dist/$name"

(cd dist && shasum -a 256 "$name" | tee "$name.sha256")
echo "Wrote dist/$name"
