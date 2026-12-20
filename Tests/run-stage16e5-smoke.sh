#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage16E5Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
v=Path('LinguaBridge/RegionCaptureView.swift').read_text(); p=Path('LinguaBridge/RegionPiPPreview.swift').read_text()
checks=[all('UIScreen.main.isCaptured' not in s and 'UIScreen.capturedDidChangeNotification' not in s for s in (v,p)), 'UIApplication.shared.connectedScenes.compactMap' in v, 'as? UIWindowScene' in v and 'windowScene.traitCollection.sceneCaptureState' in v, 'case .unspecified: return .unknown' in v and '@unknown default: return .unknown' in v, v.count('RegionSceneCaptureStatus.permitsIndependentCapture') >= 6, v.count(r'@Environment(\.isSceneCaptured)') == 1 and p.count(r'@Environment(\.isSceneCaptured)') == 2, v.count('.onChange(of: sceneCaptured)') == 1 and p.count('.onChange(of: sceneCaptured)') == 2, 'guard foregroundActive, armed == nil, pipSelection == nil, let channel' in v, 'guard foregroundActive, armed == nil, pipSelection == nil, RegionSceneCaptureStatus.permitsIndependentCapture' in v, 'RegionPiPProbe.allows(expected: config, actual: channel.config())' in v, 'if #available(iOS 27.0, *)' in v and 'ScreenCaptureKit 实验路径默认关闭' in v and '#if !targetEnvironment(simulator) && canImport(ScreenCaptureKit) && LINGUABRIDGE_SCK_PROBE' in v, 'RPSystemBroadcastPickerView' in v and 'showsMicrophoneButton = false' in v, '仅限本 App 前台' in v and 'if input.backgroundAllowed == nil { model.close() }' in p and 'guard inForeground, captureStopped?() == true' in p]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not SwiftUI runtime)')
PY
