#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage12ASmoke.swift -o "$work/smoke"
"$work/smoke"
if [[ ${1:-} == full ]]; then
  logs=${2:-$(mktemp -d)}
  python3 Tests/run-stage11z-history.py --logs "$logs" --jobs "${LB_REGRESSION_JOBS:-3}"
fi
