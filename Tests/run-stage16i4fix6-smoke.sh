#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage16I4Fix6Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/Speech.swift').read_text(); m=Path('LinguaBridge/MediaTranslationView.swift').read_text(); l=Path('LinguaBridge/Live.swift').read_text(); v=Path('LinguaBridge/LiveVideoAudio.swift').read_text()
a=s.index('    imageWorker.async {',s.index('    if waitForDrain {')); b=s.index('    imageWorker.async {',a+1); c=s.index('reply.finish(result)',b)
checks=[s.index('admission.release(ticket)',b)<c, 'reply.wait(until: deadline' in s[c:], 'try await recognize(waitForDrain: true)' in s, 'DispatchQueue.global(qos: .utility).async' in s, s.count('NativePermissionDecision.request')==2, 'NativePermissionDecision.request' in l, 'NativePermissionDecision.request' in m, m.index('acquireChild(of: owner)')<m.index('recognizer.recognitionTask(with: request)'), 'Task { @MainActor [scratch, recognizer, recognition]' in m, 'transferred = true' in m, 'guard MediaWorkerGate.shared.canAcquireChild(of: owner) else { throw error }' in m, 'MediaFileSpeech.recognize(scratch' in m and 'MediaFileSpeech.recognize(scratch' in v]
assert all(checks),[i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
