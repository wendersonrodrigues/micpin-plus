#!/bin/bash
set -euo pipefail

# Build MicPin+.app, ad-hoc signed for local use.
#
#   ./build.sh                                 installs to /Applications
#   ./build.sh "$HOME/Applications/MicPin+.app"
#   UNIVERSAL=1 ./build.sh                     arm64 + x86_64

BUNDLE_ID="io.github.wendersonrodrigues.micpinplus"

# Deliberately not "MicPin+": pgrep and the like read their argument as a
# regular expression, where that would match the original MicPin.
EXECUTABLE="MicPinPlus"

# A relative destination means relative to where the script was called from.
APP="${1:-/Applications/MicPin+.app}"
[[ $APP == /* ]] || APP="$PWD/$APP"
APP="${APP%/}"

cd "$(dirname "$0")"

if [[ $APP != *.app ]]; then
    echo "The destination must end in .app: $APP" >&2
    exit 1
fi

# Only ever replace a previous MicPin+. This keeps the original MicPin, a
# Homebrew install of it and anything else at that path out of harm's way.
if [[ -e $APP || -L $APP ]]; then
    installed=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" \
        "$APP/Contents/Info.plist" 2>/dev/null || true)

    if [[ $installed != "$BUNDLE_ID" ]]; then
        echo "Refusing to overwrite $APP: it is not MicPin+ (${installed:-no bundle identifier})." >&2
        exit 1
    fi
fi

# Everything is built aside and swapped in at the end, so a failed build never
# costs the installed app.
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT

NEW="$staging/MicPin+.app"
CONTENTS="$NEW/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

compile() {
    xcrun swiftc \
        -O \
        -target "$1-apple-macos13.0" \
        -framework AppKit \
        -framework AVFoundation \
        -framework Carbon \
        -framework CoreAudio \
        -framework IOBluetooth \
        -framework ServiceManagement \
        -o "$2" \
        Sources/*.swift
}

if [[ -n ${UNIVERSAL:-} ]]; then
    echo "Compiling universal (arm64 + x86_64)…"

    for arch in arm64 x86_64; do
        compile "$arch" "$staging/$EXECUTABLE-$arch"
    done

    lipo -create -output "$CONTENTS/MacOS/$EXECUTABLE" \
        "$staging/$EXECUTABLE-arm64" "$staging/$EXECUTABLE-x86_64"
else
    echo "Compiling for $(uname -m)…"
    compile "$(uname -m)" "$CONTENTS/MacOS/$EXECUTABLE"
fi

lipo -archs "$CONTENTS/MacOS/$EXECUTABLE"

cp Info.plist "$CONTENTS/Info.plist"
cp Resources/MicPinPlus.icns "$CONTENTS/Resources/MicPinPlus.icns"
cp LICENSE "$CONTENTS/Resources/LICENSE"

echo "Signing ad-hoc…"
codesign --force --sign - "$NEW"
codesign --verify --strict --verbose=1 "$NEW"

# Only the copy being replaced: building somewhere else must not stop the
# installed app.
running() {
    ps -axo pid=,comm= | while read -r pid path; do
        if [[ $path == "$APP/Contents/MacOS/$EXECUTABLE" ]]; then echo "$pid"; fi
    done
}

if [[ -n $(running) ]]; then
    echo "Stopping running MicPin+…"
    running | xargs kill
    while [[ -n $(running) ]]; do sleep 0.2; done
fi

mkdir -p "$(dirname "$APP")"

if [[ -e $APP ]]; then
    mv "$APP" "$staging/previous.app"
fi

if ! mv "$NEW" "$APP"; then
    [[ -e "$staging/previous.app" ]] && mv "$staging/previous.app" "$APP"
    exit 1
fi

echo "Built $APP"
