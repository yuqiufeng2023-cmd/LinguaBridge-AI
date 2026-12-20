#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,PhraseTools,Backup,PositionedTranslation}.swift Tests/Build110Stage16I4Fix10Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
b=Path('LinguaBridge/Backup.swift').read_text(); a=Path('LinguaBridge/API.swift').read_text(); app=Path('LinguaBridge/LinguaBridgeApp.swift').read_text(); s=Path('LinguaBridge/ScreenshotTools.swift').read_text(); o=Path('LinguaBridge/Speech.swift').read_text(); settings=Path('LinguaBridge/Settings.swift').read_text()
checks=[b.index('try storage.save(intent, key: ConfigurationCredentialIntent.mirrorKey') < b.index('try storage.save(intent, key: ConfigurationCredentialIntent.storageKey') < b.index('do { try mutate(edit, intent.id)'), b.index('let didApply = try applied(intent)') < b.index('try preserveInvalidJournal(ConfigurationCredentialIntent.storageKey'), b.count('hasPendingCredentialIntent()') == 5, 'LocalJSONStorage.shared.hasPendingCredentialIntent()' in a, app.count('hasPendingCredentialIntent()') == 2 and 'protectedCredentialIDs()' in app and 'ConfigurationCredentialTransaction.canRetryWithoutRecovery' in app, 'throw AppError(message: "钥匙串事务内容无法验证' in a, 'try await providerWait.run' in s, s.count('FileRepresentation(importedContentType: .image)') == 2, 'try await recognize(waitForDrain: true)' in o, 'loadTransferable(type: Data.self)' not in s, 'resetUnrecoverable(expected, in: .shared)' in app, 'credentialResetCandidate = store.credentialResetCandidate()' in settings, 'store.resetDamagedCredentialIdentity(candidate)' in settings, b.index('try storage.save(replacement, key: ConfigurationSnapshot.recoveryKey') < b.index('try storage.removeFile(key: ConfigurationCredentialIntent.storageKey)')]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
