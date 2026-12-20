#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/LiveProtocol.swift LinguaBridge/HistoryTools.swift \
  Tests/R3ClusterA4QuarantineCapacitySmoke.swift -o "$work/smoke"
"$work/smoke"
