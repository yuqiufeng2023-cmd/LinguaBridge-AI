#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/MediaSubtitle.swift Tests/Build110Stage16F3Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/MediaTranslationView.swift').read_text(); l=Path('LinguaBridge/LiveVideoAudio.swift').read_text()
a=s.index('if recognition.state != .completed { recognition.cancel() }'); b=s.index('await MediaNativeDrain.waitUntilTerminal',a); c=s.index('return try outcome.get()',b)
checks=[a<b<c,'recognition.state == .completed' in s[b:c],'try Task.checkCancellation()' in s[b:c], 'timeout.cancel()' in s[:a], 'defer { withExtendedLifetime(scratch) {} }' in s, 'MediaFileSpeech.recognize(scratch' in l, 'try check(id); try verifySource(file, stamp: stamp)\n        var next = cues' in s, '!running, !opening, !draining, durationMS > 0' in l, 'job.hasFailedSpeech && !job.busy && !job.draining' in s]
assert all(checks),checks
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
