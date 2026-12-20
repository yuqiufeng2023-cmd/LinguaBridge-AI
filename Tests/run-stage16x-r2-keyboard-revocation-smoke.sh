#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# R2-03: keyboard authorization revocation when the main app enters an
# untrusted configuration state. Portable logic plus source guards;
# no real key, network call or paid request is used.
swiftc -swift-version 5 KeyboardExtension/KeyboardCore.swift \
  KeyboardExtension/KeyboardTranslationClient.swift \
  Tests/R2KeyboardRevocationSmoke.swift -o "$work/r2-keyboard-revocation-smoke"
"$work/r2-keyboard-revocation-smoke"
python3 Tests/test-r2-keyboard-revocation.py
