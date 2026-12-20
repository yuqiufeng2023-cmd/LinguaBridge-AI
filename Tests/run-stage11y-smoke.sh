#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage11YSmoke.swift -o "$work/smoke"
"$work/smoke"
bash Tests/run-stage11y-replay.sh
case "${1:-}" in
  full) bash Tests/run-stage11x-smoke.sh full ;;
  "") ;;
  *) echo 'usage: bash Tests/run-stage11y-smoke.sh [full]' >&2; exit 2 ;;
esac
