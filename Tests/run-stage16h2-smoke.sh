#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Strict warning gate is limited to portable production sources. Apple-only
# branches require Xcode and are not represented by this check.
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors -typecheck LinguaBridge/{API,LiveProtocol,SegmentQueue,PhraseTools,Backup,HistoryTools,PositionedTranslation,RegionCaptureChannel,MediaSubtitle}.swift
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift Tests/Build110Stage16H2Smoke.swift -o "$work/smoke"
"$work/smoke"
