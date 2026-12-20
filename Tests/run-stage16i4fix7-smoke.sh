#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage16I4Fix7Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionPiPPreview.swift').read_text()
retire=s[s.index('private func beginRetirementRecovery'):s.index('private func finishRetirement')]
close=s[s.index('private func close(nativeTerminal:'):s.index('private func beginRetirementRecovery')]
restore=s[s.index('private func restoreAudio()'):s.index('func pictureInPictureControllerDidStart')]
reset=s[s.index('func mediaServicesReset()'):s.index('func enteredBackground()')]
checks={
 'single model-owned notification':s.count('publisher(for: AVAudioSession.mediaServicesWereResetNotification)')==1,
 'observer installed during acquisition':s.index('audioOwner = owner; audioRoot')<s.index('observeAudioReset(owner: owner)')<s.index('try session.setCategory(.playback'),
 'preparation revalidates ownership after native calls':s.count('guard !terminated, audioOwner == owner else { return }')==2,
 'old reset fenced': 'audioResetFence.accepts(owner), audioOwner == owner' in s,
 'retired reset discards snapshot':'if retiring { oldAudio = nil; return }' in reset,
 'observer kept through retirement':'audioResetObservation?.cancel()' not in close and 'audioResetObservation?.cancel()' not in retire,
 'terminal clears before restoration': restore.index('audioResetFence.clear()')<restore.index('let previous = oldAudio'),
 'deferred attach checks lifetime':'view.attachmentLifetime.valid, let model' in s,
 'dismantle invalidates before callback':s.index('uiView.attachmentLifetime.invalidate()')<s.index('let cleanup = uiView.onDismantle'),
 'detach verifies layer identity':'guard videoLayer === layer, !terminated else { return }' in s,
 'failed-start terminal gated':'close(nativeTerminal: terminal)' in s and 'RegionPiPRetirementPolicy.canReleaseFailedStart(pending: starting' in s,
 'stale playback reports paused':'return self.controllerID != controllerID || terminated || !playing' in s and 'pausedSnapshot.sync(controllerID:' in s,
 'no guessed release': 'finishRetirement(' not in retire and 'restoreAudio(' not in retire,
}
for label, ok in checks.items(): assert ok, label
print(f'PASS {len(checks)} PiP source integration checks (not native runtime)')
PY
