#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage11QSmoke.swift -o "$work/smoke"
"$work/smoke"
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage11PSmoke.swift -o "$work/previous"
"$work/previous"
for f in LinguaBridge/*.swift BroadcastOCR/*.swift; do swiftc -frontend -parse -swift-version 5 "$f"; done
printf 'PASS all production Swift syntax\n'
