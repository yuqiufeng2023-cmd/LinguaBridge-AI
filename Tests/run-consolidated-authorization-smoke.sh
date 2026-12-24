#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,PhraseTools,Backup,PositionedTranslation}.swift Tests/Build110Consolidated8AuthorizationSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
p=Path('LinguaBridge'); a=(p/'API.swift').read_text(); c=(p/'Extras.swift').read_text(); v=(p/'LiveCameraScanner.swift').read_text(); s=(p/'ScreenshotTools.swift').read_text().split('@MainActor struct ScreenTranslationView:')[1]; store=(p/'LinguaBridgeApp.swift').read_text()
assert 'authorizePart: allowed' in a and 'guard allowed() else' in a
assert all('AuthorizedCloudTranslation(' in x for x in (c,v,s))
assert 'credentialRevision: store.credentialRevision' in c and '.onChange(of: store.credentialRevision)' in c
assert 'KeyStore.matchesFingerprint(r.credentialFingerprint, provider: provider)' in c
assert 'captured == context, localFirst || provider.appleAIUnavailable || provider.isAppleFoundationModels || KeyStore.matches(key, provider: provider)' in v
assert 'activeRoute != current' in s and 'activeAutomaticAttempt' in s
assert 'try !ScreenshotInbox.matchesContents(ticket, automatic: true)' in s
assert s.index('let request = AuthorizedCloudTranslation') < s.index('try ScreenshotInbox.acknowledge(ticket, automatic: true)',s.index('private func start(data:')) < s.index('resultRoute = capturedRoute')
for src,scope in [(c,'comparison'),(v,'camera'),(s,'screen')]:
    assert f'TranslationRunLease.shared.begin(.{scope}, id: id)' in src and f'TranslationRunLease.shared.finish(.{scope}, id: id)' in src
assert 'vaultMutationAttempted = true' in store and 'ConfigurationCredentialTransaction.canRetryWithoutRecovery' in store
print('PASS C8: source integration guards (not native UI execution)')
PY
