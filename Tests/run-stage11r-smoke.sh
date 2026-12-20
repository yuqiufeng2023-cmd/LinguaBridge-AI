#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for stage in 11R 11O 11N 11M 9W; do
  swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift "Tests/Build110Stage${stage}Smoke.swift" -o "$work/smoke"
  "$work/smoke"
done
bash Tests/run-stage11q-smoke.sh
