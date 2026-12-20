#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift Tests/Build110Stage16B3Smoke.swift -o "$work/stage16b3"
"$work/stage16b3"
