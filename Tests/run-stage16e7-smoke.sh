#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift LinguaBridge/RegionNativeCaptureProbe.swift Tests/Build110Stage16E7Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionNativeCaptureProbe.swift').read_text(); p=Path('LinguaBridge/RegionCaptureView.swift').read_text(); x=Path('LinguaBridge.xcodeproj/project.pbxproj').read_text()
checks=['&& LINGUABRIDGE_SCK_PROBE' in s and '&& LINGUABRIDGE_SCK_PROBE' in p, 'LINGUABRIDGE_SCK_PROBE' not in x, 'SCContentSharingPicker.shared' in s and 'picker.present()' in s, ('config.capturesAudio = false' in s and 'config.showsCameraControl = false; config.showsMicrophoneControl = false' in s and 'microphoneEnabled: filter.isMicrophoneEnabled' in s and 'cameraEnabled: filter.isCameraEnabled' in s and 'guard RegionNativeCaptureAdmission.permits(' in s), s.count('addStreamOutput(')==1 and 'type: .screen' in s, 'CVPixelBufferLockBaseAddress' not in s and 'ocrConfig: enableOCR ? ocrConfig : nil' in s and 'URLSession' not in s, 'if value == .background { model.sceneBackgrounded() }' in s and 'guard backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime) else { stop(); return }' in s, 'interactiveDismissDisabled(model.busy)' in s, 'MediaWorkerGate.shared.acquire()' in p and 'releaseOwnership()' in s, 'RPSystemBroadcastPickerView' in p, 'RegionNativeCaptureProbe.swift' in x, 'screen-capture' not in Path('LinguaBridge/Info.plist').read_text()]
assert all(checks), [i+1 for i,v in enumerate(checks) if not v]
print(f'PASS {len(checks)} integration checks (not native runtime)')
PY

python3 Tests/test-c28-r3-sck-compat.py
