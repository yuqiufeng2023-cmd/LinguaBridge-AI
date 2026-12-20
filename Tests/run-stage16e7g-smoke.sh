#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors -strict-concurrency=complete LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift LinguaBridge/RegionNativeCaptureProbe.swift Tests/Build110Stage16E7GSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionNativeCaptureProbe.swift').read_text(); p=Path('LinguaBridge/RegionPiPPreview.swift').read_text(); v=Path('LinguaBridge/RegionCaptureView.swift').read_text(); m=Path('LinguaBridge/MediaSubtitle.swift').read_text()
checks=[
'backgroundRequested, continuous, lifecycle.phase == .running' in s,
'lifecycle.ticket == session && mediaRoot == root && MediaWorkerGate.shared.owns(root)' in s,
'backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime)' in s,
'self.liveGate.renderCue(current: self.callbacks?.liveCue()' in s,
'allowed: self.liveExecutionAllowed' in s,
'self.lifecycle.ticket == session, self.mediaRoot == root' in s,
'let release = releaseLease; releaseLease = nil; mediaRoot = nil; release?()' in s,
'return (root: lease, release: { MediaWorkerGate.shared.release(lease) })' in v,
'var backgroundAllowed: (() -> Bool)? = nil' in p,
'RegionNativePiPPolicy.canKeep(foreground: inForeground' in p,
'MediaWorkerGate.shared.acquireRenderer(of: liveInput.root)' in p,
'MediaWorkerGate.shared.ownsRenderer(audioOwner, of: liveInput.root)' in p,
'guard owner == root, rendererChild == nil' in m,
'livePollTask?.cancel(); livePollTask = nil' in p,
'closeLiveCapture?()' in p,
'liveRenderGate.permits(liveCue, current: current, allowed: true)' in p,
'liveRenderGate.select(nil); _ = liveRaster.select(nil); videoLayer?.flushAndRemoveImage()' in p,
'if input.backgroundAllowed == nil { model.close() }' in p,
'guard inForeground, captureStopped?() == true' in p,
'RegionOverlayGuard.marker' in p,
('config.capturesAudio = false' in s and 'config.showsCameraControl = false; config.showsMicrophoneControl = false' in s and 'microphoneEnabled: filter.isMicrophoneEnabled' in s and 'cameraEnabled: filter.isCameraEnabled' in s and 'guard RegionNativeCaptureAdmission.permits(' in s),
'beginBackgroundTask' not in s and 'AVAudioSession' not in s,
'if !busy { enableBackground = false; pendingBackground = false; showNativePiP = false }' in s,
'LINGUABRIDGE_SCK_PROBE' not in Path('LinguaBridge.xcodeproj/project.pbxproj').read_text(),
'screen-capture' not in Path('LinguaBridge/Info.plist').read_text()]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
