#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Include the actual production gate, state and direction wiring. Substitute
# only the system availability query and the unrelated app error wrapper.
{
  printf '%s\n' 'import Foundation' 'struct AppError: Error { let message: String }'
  sed -n '/^@MainActor final class ApplePackProbeGate</,/^\/\/ Apple language-pack download list\./p' LinguaBridge/OfflineTranslation.swift | sed '$d'
  cat Tests/Build110Stage9MSmoke.swift
} > "$work/AppleProbes.swift"
swiftc -parse-as-library -swift-version 5 -warnings-as-errors "$work/AppleProbes.swift" -o "$work/check"
"$work/check"
