#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} == full ]]; then
  logs=${2:-$(mktemp -d)}
  echo "Regression logs: $logs"
  python3 Tests/run-stage11z-history.py --logs "$logs" --jobs "${LB_REGRESSION_JOBS:-3}"
else
  [[ $# == 0 ]] || { echo 'usage: bash Tests/run-stage11z-smoke.sh [full [log-directory]]' >&2; exit 2; }
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage11ZSmoke.swift -o "$work/smoke"
  "$work/smoke"
  bash Tests/run-stage11z-replay.sh
fi
