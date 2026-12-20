#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,MediaSubtitle,PositionedTranslation}.swift Tests/Build110Stage16I4Fix11CSmoke.swift -o "$work/smoke"
python3 - "$work/smoke" <<'PY'
import subprocess,sys
subprocess.run([sys.argv[1]], check=True, timeout=30)
PY
python3 - <<'PY'
from pathlib import Path
m=Path('LinguaBridge/MediaTranslationView.swift').read_text(); p=Path('LinguaBridge/PositionedTranslation.swift').read_text()
s=m[m.index('private static let importWait'):m.index('  func reset() {')]
checks={
 'no global audio gate in import': 'MediaWorkerGate' not in s,
 'both pickers use shared admission': s.count('beginImport(expectsVideo:')==3 and 'Self.importWait.run(timeout: Self.importTimeout)' in s,
 'bounded import deadline': 'importTimeout: Duration = .seconds(600)' in s,
 'generation checked before commit': s.index('self.photoGeneration == id') < s.index('guard self.clearSelection() else { return }') < s.index('self.importedLease = result.lease'),
 'scope survives real copy': s.index('startAccessingSecurityScopedResource()') < s.index('NSFileCoordinator().coordinate') and 'defer { if scoped { url.stopAccessingSecurityScopedResource() } }' in s,
 'explicit cancellation and background IO': 'checkpoint: cancellation.check' in s and 'onCancel: { cancellation.cancel() }' in s and 'DispatchQueue.global(qos: .userInitiated).async' in s,
 'native lifetime extends through validation': s.index('let lease = try await load()') < s.index('OpusTranscoder.isOggOpus(lease.url)') < s.index('Self.transcodeOpus(lease: lease') < s.index('let video = try await Self.validateImport(effectiveURL)') < s.index('return ValidatedImport(lease: lease, url: effectiveURL, video: video)'),
 'actual audio gate retained for translation': 'MediaWorkerGate.shared.acquire()' in m[m.index('  func reset() {'):],
 'physical-copy capacity': 'guard copyLock.try()' in Path('LinguaBridge/MediaSubtitle.swift').read_text() and 'defer { copyLock.unlock() }' in Path('LinguaBridge/MediaSubtitle.swift').read_text(),
 'bounded abandonment': 'guard lease.beginAbandon(ticket)' in p and 'lease.nativeCancelFinished(ticket)' in p and 'lease.release(ticket)' in p,
}
assert all(checks.values()), [k for k,v in checks.items() if not v]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
