#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage16I4Fix5Smoke.swift -o "$work/fix5"
"$work/fix5"
