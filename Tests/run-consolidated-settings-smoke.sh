#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift Tests/Build110Consolidated5SettingsSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
p=Path('LinguaBridge/LinguaBridgeApp.swift').read_text(); l=Path('LinguaBridge/Live.swift').read_text(); a=Path('LinguaBridge/API.swift').read_text()
t=p[p.index('@MainActor struct TextTranslationPage:'):p.index('@MainActor struct InterpreterView:')]
i=p[p.index('@MainActor struct InterpreterView:'):p.index('struct TextInputView:')]
s=Path('LinguaBridge/ScreenshotTools.swift').read_text(); s=s[s.index('@MainActor struct ScreenshotView:'):s.index('struct ShortcutGuideView:')]
checks=[
 'defer { credentialRevision = UUID() }' in p,
 'configuration = next\n      credentialRevision = UUID()' in p,
 'appleOffline: appleOffline, cloudSettings: cloudSettings' in t,
 '.onChange(of: cloudSettings)' in t,
 'captured.cloudSettings?.prompt' in t,
 'preferenceSnapshot: captured.cloudSettings?.preferences' in t,
 'accepts(captured, id: id) && (p.isAppleFoundationModels || KeyStore.matches(key, provider: p))' in t,
 'guard p.isAppleFoundationModels || KeyStore.matches(key, provider: p)' in t,
 'route.cloudSettings?.style' in i,
 'route.cloudSettings?.prompt' in i,
 'preferenceSnapshot: route.cloudSettings?.preferences' in i,
 '&& (p.isAppleFoundationModels || KeyStore.matches(key, provider: p))' in i,
 'guard offline || p.isAppleFoundationModels || KeyStore.matches(key, provider: p)' in i,
 'KeyStore.matchesFingerprint(draftPreviewCredential, provider: store.current)' in i,
 'draftPreviewCredential = offline ? nil : KeyStore.fingerprint(key)' in i,
 'prompt = route.cloudSettings?.prompt' in l,
 'preferenceSnapshot: route.cloudSettings?.preferences' in l,
 '&& (p.isAppleFoundationModels || KeyStore.matches(key, provider: p))' in l,
 'guard p.isAppleFoundationModels || KeyStore.matches(key, provider: p)' in l,
 'KeyStore.matchesFingerprint(draftPreviewCredential, provider: store.current)' in l,
 'draftPreviewCredential = KeyStore.fingerprint(key)' in l,
 'self.cloudSettings = offline ? nil : cloudSettings' in a,
 'return expected.utf8.elementsEqual(current.utf8)' in a,
 'positioned: positioned, cloudSettings: cloudSettings' in s,
 'activeTranslationID == id && !Task.isCancelled && store.configurationWritable' in s,
 'if activeTranslationID != nil { cancel() }' in s,
 'activeTranslationID = nil\n          requestID = UUID()\n          task?.cancel()' in s,
 '.onChange(of: cloudSettings) { _, _ in invalidateTranslation() }' in s,
 'preferenceSnapshot: context.cloudSettings?.preferences, authorizePart:' in s,
 'acceptsTranslation(context, id: id) && (p.isAppleFoundationModels || KeyStore.matches(key, provider: p))' in s,
 'guard p.isAppleFoundationModels || KeyStore.matches(key, provider: p)' in s,
 'guard acceptsTranslation(context, id: id) else { return }' in s,

]
assert all(checks), [n+1 for n,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native UI execution)')
PY
