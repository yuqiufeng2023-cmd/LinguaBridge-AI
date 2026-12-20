#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage11WSmoke.swift -o "$work/smoke"
"$work/smoke"
bash Tests/run-stage11w-replay.sh
case "${1:-}" in
  full) bash Tests/run-stage11v-smoke.sh full ;;
  "") bash Tests/run-stage11v-smoke.sh ;;
  *) echo 'usage: bash Tests/run-stage11w-smoke.sh [full]' >&2; exit 2 ;;
esac
