#!/usr/bin/env bash
# Portable review. No network credentials, signing or native SDK needed.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bash Tests/run-build110-review.sh full
# The legacy "full" runner predates some standalone 10L and 11-series suites.
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift \
  Tests/Build110Stage10LSmoke.swift -o "$work/10l"
"$work/10l"
bash Tests/run-stage11i-smoke.sh
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift \
  Tests/Build110Stage11BSmoke.swift -o "$work/11b"
"$work/11b"
for stage in 11A 11J 11K 11L 9O 9Z 9U 9X; do
  swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift \
    "Tests/Build110Stage${stage}Smoke.swift" -o "$work/stage"
  "$work/stage"
done
bash Tests/run-stage11u-smoke.sh
