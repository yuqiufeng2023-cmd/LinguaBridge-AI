#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage16I4Fix4Smoke.swift -o "$work/fix4"
"$work/fix4"
