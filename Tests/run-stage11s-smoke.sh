#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage11SSmoke.swift -o "$work/smoke"
"$work/smoke"
bash Tests/run-stage11r-smoke.sh
