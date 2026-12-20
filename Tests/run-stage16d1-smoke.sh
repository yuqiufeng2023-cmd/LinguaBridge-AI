#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift Tests/Build110Stage16D1Smoke.swift -o "$work/stage16d1"
"$work/stage16d1"
