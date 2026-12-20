#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage11KSmoke.swift -o "$work/smoke"
"$work/smoke"
