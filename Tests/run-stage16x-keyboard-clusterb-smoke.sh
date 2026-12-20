#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Cluster B: keyboard credential binding (P1-02), replacement safety
# (P1-07) and Google v2 / Apple-offline disclosure (P2). Portable logic
# only; no real key, network call or paid request is used.
swiftc -swift-version 5 KeyboardExtension/KeyboardCore.swift \
  KeyboardExtension/KeyboardTranslationClient.swift \
  Tests/KeyboardClusterBSmoke.swift -o "$work/keyboard-clusterb-smoke"
"$work/keyboard-clusterb-smoke"
