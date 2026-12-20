#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PhraseTools.swift LinguaBridge/Backup.swift LinguaBridge/HistoryTools.swift Tests/Build110Stage16C2Smoke.swift -o "$work/stage16c2"
"$work/stage16c2"
