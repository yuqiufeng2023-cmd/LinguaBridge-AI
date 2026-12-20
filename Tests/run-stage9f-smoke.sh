#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Include the exact production job, gate and worker in the fixture's file (job is private).
{
  printf '%s\n' 'import Foundation' 'struct AppError: Error { let message: String }'
  sed -n '/^private struct OfflineTranslationJob {/,/^}/p' LinguaBridge/OfflineTranslation.swift
  sed -n '/^@MainActor final class AppleTranslationCallGate {/,/^}/p' LinguaBridge/OfflineTranslation.swift
  sed -n '/^@MainActor private struct OfflineTranslationWorker: View {/,/^}/p' LinguaBridge/OfflineTranslation.swift
  cat Tests/Build110Stage9FSmoke.swift
} > "$work/AppleCalls.swift"
swiftc -parse-as-library -swift-version 5 -warnings-as-errors "$work/AppleCalls.swift" -o "$work/smoke"
"$work/smoke"
