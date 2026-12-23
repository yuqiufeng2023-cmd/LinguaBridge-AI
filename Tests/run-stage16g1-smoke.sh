#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift Tests/Build110Stage16G1Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/LinguaBridgeApp.swift').read_text(); p=s[s.index('@MainActor struct TextTranslationPage:'):s.index('@MainActor struct InterpreterView:')]; c=Path('LinguaBridge/Extras.swift').read_text()
checks=[ 'appleOffline: appleOffline, cloudSettings: cloudSettings)' in p, ('Label("选择翻译引擎", systemImage: "cpu")' in p and 'Button { pageEngineID = "apple"; appleOffline = true }' in p and 'selectPageProvider(provider)' in p and 'store.active = provider.id\n    appleOffline = false' in p), 'AppleFeatureTranslationHost(translator: appleTranslator)' in p and 'AppleFeatureTranslationHost(translator: appleTranslator)' in c, '.onChange(of: appleOffline)' in p, 'appleTranslator.cancel()' in p and 'appleTranslator.cancel()' in c, 'let useOffline = captured.appleOffline || p.appleAIUnavailable' in p and 'if useOffline, let issue = AppleTextRoutePolicy.issue' in p, 'if useOffline {' in p and 'translated = try await appleTranslator.translate' in p, p.index('translated = try await appleTranslator.translate') < p.index('} else {\n          let key = p.isAppleFoundationModels ? "" : try KeyStore.requireAvailableKey(p)\n          translated = try await TranslationAPI'), 'if streamTranslation && !useOffline' in p, 'model: model, kind: .text))' in p and 'resultEngine = useOffline' in p, 'slots.filter { !$0.useApple }.compactMap' in c, 'jobs.count + appleSlots.count == slots.count' in c, 'AppleTextRoutePolicy.validComparison' in c, 'defer { TranslationRunLease.shared.finish(.comparison, id: id); busy = false; cancelling = false; task = nil }' in c, 'runID == id else' in c, 'KeyStore.availableKey(p)' in c, 'if !busy, let issue = validationIssue' in c]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native UI execution)')
PY
