#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,MediaSubtitle,PositionedTranslation,LiveProtocol}.swift Tests/Build110Stage16I4Fix9Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/Speech.swift').read_text(); m=Path('LinguaBridge/MediaTranslationView.swift').read_text(); v=Path('LinguaBridge/LiveVideoAudio.swift').read_text()
checks=[ 'let imageWorker = imageWorkers[lane]' in s, 'admission.abandon(ticket, nativeCancel: needsNativeCancel)' in s, 'defer { ImageOCR.admission.nativeCancelFinished(ticket) }' in s, 'try await recognize(waitForDrain: true)' in s, 'SpeechStallPolicy.action(' in s, 'stallRecoveryUsed = true' in s, 'self.stallRecoveryUsed = false' in s, 'MediaSpeechRetry.run(onDevice: onDevice, authorize: authorize)' in m, 'let timedOut = MediaSpeechAttemptTimeout()' in m, m.index('if recognition.state != .completed {\n      transferred = true') < m.index('return try outcome.get()'), 'onDevice: plan.onDevice, owner: owner) {\n        try check(id); try verifyAuthorization(plan)' in m, 'onDevice: plan.localSpeech, owner: owner) {\n      try check(id); try verifyAuthorization(plan)' in v]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
