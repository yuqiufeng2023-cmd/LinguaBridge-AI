#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage11GSmoke.swift -o "$work/smoke"
"$work/smoke"
bash Tests/run-stage11f-smoke.sh
