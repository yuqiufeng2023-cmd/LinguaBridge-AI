#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PhraseTools.swift LinguaBridge/Backup.swift Tests/Build110Stage16C1Smoke.swift -o "$work/stage16c1"
"$work/stage16c1"
