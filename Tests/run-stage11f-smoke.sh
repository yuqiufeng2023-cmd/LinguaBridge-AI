#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for stage in 11F 11E 11D 9Q 9R 9S; do
  swiftc -swift-version 5 LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift "Tests/Build110Stage${stage}Smoke.swift" -o "$work/smoke"
  "$work/smoke"
done
for f in LinguaBridge/*.swift BroadcastOCR/*.swift; do swiftc -frontend -parse -swift-version 5 "$f"; done
printf 'PASS all production Swift syntax\n'
while IFS= read -r -d '' f; do bash -n "$f"; done < <(find Tests Scripts -name '*.sh' -print0)
printf 'PASS shell syntax\n'
