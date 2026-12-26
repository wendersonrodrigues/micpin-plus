#!/bin/bash
set -euo pipefail

# Runs the decision tests. No XCTest, so the Command Line Tools are enough.
#
#   ./test.sh                   tests
#   ./test.sh render <dir>      draws the interface to PNG files in <dir>,
#                               including the README's screenshot.png

if [[ ${1:-} == render ]]; then
    # Resolved before changing directory.
    dir="${2:?usage: ./test.sh render <dir>}"
    [[ $dir == /* ]] || dir="$PWD/$dir"
fi

cd "$(dirname "$0")"

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

if [[ ${1:-} == render ]]; then
    app=()

    for source in Sources/*.swift; do
        [[ $source == Sources/main.swift ]] || app+=("$source")
    done

    xcrun swiftc -parse-as-library -o "$out/render" "${app[@]}" Tests/render.swift
    "$out/render" "$dir"
else
    xcrun swiftc -o "$out/tests" Sources/Decision.swift Sources/Strings.swift \
        Sources/Project.swift Tests/main.swift
    "$out/tests"
fi
