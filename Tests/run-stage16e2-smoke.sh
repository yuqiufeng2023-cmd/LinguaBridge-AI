#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage16E2Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionPiPPreview.swift').read_text()
a=s[s.index('private func beginRetirementRecovery'):s.index('private func finishRetirement')]
b=s[s.index('private func finishRetirement'):s.index('func audioInterrupted')]
checks={
 'watch independent of UI': 'retirementTask = Task' in a and '[weak self, weak candidate]' in a,
 'identity guard': 'self.retiringController === candidate' in a,
 'no guessed release': all(x not in a for x in ('finishRetirement(', 'restoreAudio(', 'MediaWorkerGate.shared.release', 'retiringOwner = nil')),
 'timeout explicit': 'self.retirementNeedsAttention = true' in a,
 'terminal cancels watcher': 'retirementTask?.cancel()' in b,
 'terminal restores audio': 'restoreAudio()' in b,
 'stop start animation revokes': 'close(nativeTerminal: false, nativeStopping: true)' in s,
 'late start stop only once': 'guard !retiringHandledLateStart' in s,
 'suspended guarded': '!pictureInPictureController.isPictureInPictureSuspended' in s,
 'retry after dismissal via new prepare': 'old.retryRetirement()' in s,
}
for label, ok in checks.items(): assert ok, label
print(f'PASS {len(checks)} PiP integration source checks (not native runtime)')
PY
