#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift LinguaBridge/RegionNativeCaptureProbe.swift Tests/Build110Stage16E7BSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionNativeCaptureProbe.swift').read_text(); p=Path('LinguaBridge/RegionCaptureView.swift').read_text()
checks=['@State private var enableOCR = false' in s, 'ocrConfig: enableOCR ? ocrConfig : nil' in s, 'callbacks.activateOCR()' in s and 'lifecycle.phase == .running' in s, 'SCFrameStatus(rawValue: rawStatus) == .complete' in s, 'kCGImagePropertyOrientation' in s, 'RegionNativeOCRPolicy.crop(' in s, 'RegionOCRLanguagePlan.resolve' in s, 'RegionOCRTextCollector.collect' in s, 'policy.finish(ticket' in s and 'policy.revoke()' in s, 'if stream != nil { invalidate() }' in s and 'unexpectedTermination = true' in s, 'x: crop.x, y: crop.y, width: crop.width, height: crop.height, landscape: landscape, language: sourceID' in p, 'URLSession' not in s and 'Data.write' not in s, 'if value == .background { model.sceneBackgrounded() }' in s and 'guard backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime) else { stop(); return }' in s, 'screen-capture' not in Path('LinguaBridge/Info.plist').read_text(), 'lifecycle.phase != .idle || drainingOCR' in s, s.index('sampleQueue.async',s.index('private func clearStream')) < s.index('self.releaseOwnership()',s.index('private func clearStream'))]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
