#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,PositionedTranslation,PhraseTools,Backup}.swift Tests/Build110Stage16I4Fix1Smoke.swift -o "$work/smoke"
"$work/smoke"
