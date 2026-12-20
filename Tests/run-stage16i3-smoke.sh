#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/PhraseTools.swift LinguaBridge/Backup.swift Tests/Build110Stage16I3Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
v=Path('LinguaBridge/BackupView.swift').read_text(); s=Path('LinguaBridge/API.swift').read_text()
assert 'try OCRPhotoImport.read(url, limit: BackupEncryption.maximumFileBytes, check: { try Task.checkCancellation() })' in v
worker=v[v.index('nonisolated private static func readImport'):v.index('  var body: some View')]
assert worker.index('startAccessingSecurityScopedResource') < worker.index('try OCRPhotoImport.read(url, limit: BackupEncryption.maximumFileBytes, check:') < worker.index('try ConfigurationBackup.decode(data, knownKeys: KeyStore.backupCheckKeys([]))')
assert 'defer { if access { url.stopAccessingSecurityScopedResource() } }' in worker
assert 'catch is CancellationError' in worker
operation=v[v.index('private func startWorker'):v.index('nonisolated private static func readImport')]
assert operation.index('guard let id = operation.begin()') < operation.index('Task.detached(priority: .utility)') < operation.index('try await worker.value')
assert operation.index('guard operation.accepts(id), !worker.isCancelled') < operation.index('switch result') < operation.index('document = BackupDocument(data: data); exporting = true')
assert operation.count('guard operation.accepts(id), !worker.isCancelled else { return }') == 2
assert 'defer { if operation.finish(id) { workerTask = nil } }' in operation
assert operation.count('try Task.checkCancellation()') == 2
assert 'operation.invalidate()' in v and 'workerTask?.cancel()' in v
assert 'startWorker(reading: true) { try Self.readImport(url) }' in v
assert 'startWorker { .sealed(try BackupEncryption.seal(data, password: captured)) }' in v
decrypt=v[v.index('private func decryptImport()'):v.index('func restore(')]
assert decrypt.index('startWorker {') < decrypt.index('BackupEncryption.open(data, password: captured)') < decrypt.index('try Task.checkCancellation()') < decrypt.index('ConfigurationBackup.decode(clear, knownKeys: KeyStore.backupCheckKeys([]))')
assert v.count('guard !processing, !importing, !exporting else { return }') == 2
assert 'restoreGlossary = false; restorePreferences = false' in v
assert 'if processing {\n          invalidateWorker()' in v
gate=Path('LinguaBridge/Backup.swift').read_text().split('struct BackupOperationGate {',1)[1].split('struct BackupPreferences:',1)[0]
assert 'guard activeID == nil else { return nil }' in gate
assert 'activeID == id && !invalidated' in gate
assert 'guard activeID == id else { return false }' in gate
assert 'if activeID != nil { invalidated = true }' in gate
assert 'try backup.checkExportSecrets(knownKeys: KeyStore.backupCheckKeys([]))' in v
assert 'FileHandle(forReadingFrom: url)' not in v
settings=Path('LinguaBridge/Settings.swift').read_text()
glossary_worker=settings[settings.index('private func readGlossary'):settings.index('private func checkedGlossary')]
assert glossary_worker.index('Task.detached(priority: .utility)') < glossary_worker.index('startAccessingSecurityScopedResource') < glossary_worker.index('OCRPhotoImport.read(url, limit: 64 * 1024, check:') < glossary_worker.index('let validated = try TranslationPreferences.importedGlossary(data)') < glossary_worker.index('let keys = try KeyStore.backupCheckKeys(providers)') < glossary_worker.index('return try ConfigurationSecretScanner.checkGlossary(validated, knownKeys: keys)') < glossary_worker.index('try await worker.value')
assert 'defer { if access { url.stopAccessingSecurityScopedResource() } }' in glossary_worker
assert 'guard glossaryReadTask == nil else { return }' in glossary_worker
assert glossary_worker.index('guard glossaryReadID == id, !worker.isCancelled') < glossary_worker.index('guard glossary == previous') < glossary_worker.index('guard store.providers == providers, store.credentialRevision == revision') < glossary_worker.index('glossaryPending = imported') < glossary_worker.index('confirmGlossaryImport = true')
assert 'guard glossary == glossaryBeforeImport, let pending = glossaryPending' in settings
assert 'glossary = try checkedGlossary(pending)' in settings
assert 'let keys = try KeyStore.backupCheckKeys(store.providers)' in settings
assert 'let providers = store.providers' in glossary_worker and 'let revision = store.credentialRevision' in glossary_worker
checker=settings[settings.index('private func checkedGlossary'):settings.index('var body: some View',settings.index('private func checkedGlossary'))]
assert 'return try ConfigurationSecretScanner.checkGlossary(validated, knownKeys: keys)' in checker
backup=Path('LinguaBridge/Backup.swift').read_text()
assert 'if try ConfigurationSecretScanner.containsSecret(in: fields, knownKeys: knownKeys)' in backup
assert 'guard try containsSecret(in: [validated], knownKeys: knownKeys) == false' in backup
assert 'if matches(value) { return true }' in backup
assert 'if let decoded = percentDecoded(value), matches(decoded) { return true }' in backup
assert 'decoded.append(high * 16 + low)' in backup
assert 'return changed ? String(decoding: decoded, as: UTF8.self) : nil' in backup
assert 'regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil ||' in backup
assert 'keys.contains(where: { text.contains($0) })' in backup
assert 'var supportsGoogleNMT: Bool { mode == .googleTranslate && migratedModelID(model) == "nmt" }' in s
assert 'mode == .googleTranslate && !supportsGoogleNMT' in s and 'guard provider.supportsGoogleNMT, let target' in s
assert 'provider.mode == .googleTranslate && !provider.supportsGoogleNMT' in settings
ledger=s[s.index('final class UsageLedger:'):s.index('// Feature-specific preference')]
assert ledger.count('maximumBytes: Self.maximumBytes') == 3
assert 'glossary: includeGlossary ? glossary : nil' in v
assert 'glossaryForRestore(selected: restoreGlossary, expected: glossaryBeforeRestore, current: glossary)' in v
assert v.index('store.applyConfiguration(providers:') < v.index('if let restoredGlossary { glossary = restoredGlossary }')
screen=Path('LinguaBridge/ScreenshotTools.swift').read_text()
assert 'guard regionOriginal.record(original)' in screen and 'guard recognizedOriginal.record(original)' in screen
assert 'recognizedOriginal = ""' not in screen
app=Path('LinguaBridge/LinguaBridgeApp.swift').read_text()
assert 'guard ocrOriginal.record(text)' in app and 'case .ocrRecovery:' in app
print('PASS: backup, glossary, OCR and ledger source integration checks (not native execution)')
PY
