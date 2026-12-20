#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage11TSmoke.swift -o "$work/smoke"
"$work/smoke"
for stage in 8Z 9I; do
  swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift "Tests/Build110Stage${stage}Smoke.swift" -o "$work/previous"
  "$work/previous"
done
bash Tests/run-stage11s-smoke.sh
