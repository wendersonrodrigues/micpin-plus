#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

# Runs the decision tests. No XCTest, so the Command Line Tools are enough.

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

xcrun swiftc -o "$out/tests" Sources/Decision.swift Sources/Strings.swift Tests/main.swift
"$out/tests"
