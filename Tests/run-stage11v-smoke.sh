#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift \
  Tests/Build110Stage11VSmoke.swift -o "$work/motion"
"$work/motion"
mix() {
  swiftc -swift-version 5 "$1/LinguaBridge/RegionCaptureChannel.swift" Tests/Stage11VMix.swift -o "$work/mix"
  "$work/mix" "$2"
}
if [[ -n ${STAGE11U_ROOT:-} ]]; then mix "$STAGE11U_ROOT" 11U; fi
mix . 11V
bash Tests/run-stage11v-replay.sh
case "${1:-}" in
  full) bash Tests/run-stage11u-strict.sh ;;
  "") bash Tests/run-stage11u-smoke.sh ;;
  *) echo "usage: bash Tests/run-stage11v-smoke.sh [full]" >&2; exit 2 ;;
esac
