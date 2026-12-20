#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for stage in 11O 11N 11M 11L 11K 11J 11A 9O 9W 9Z 9I 9U 9X; do
  swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift "Tests/Build110Stage${stage}Smoke.swift" -o "$work/smoke"
  "$work/smoke"
done
