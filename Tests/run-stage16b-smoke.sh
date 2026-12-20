#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 LinguaBridge/API.swift KeyboardExtension/KeyboardCore.swift KeyboardExtension/KeyboardTranslationClient.swift Tests/Build110Stage16BSmoke.swift -o "$work/stage16b"
"$work/stage16b"
