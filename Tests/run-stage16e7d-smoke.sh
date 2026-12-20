#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors -strict-concurrency=complete LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift LinguaBridge/RegionNativeCaptureProbe.swift Tests/Build110Stage16E7DSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionNativeCaptureProbe.swift').read_text()
checks=[
'@State private var enableContinuous = false' in s,
'guard enabled, continuous, let translationPair' in s,
'guard enabled, !continuous, let translationPair' in s,
'AppleTranslationCallGate.shared.translate(id: work.id' in s,
'if value == .background { model.sceneBackgrounded() }' in s and 'guard backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime) else { stop(); return }' in s,
'liveGate.revoke(); liveTask?.cancel(); liveCaption = ""' in s,
'guard lifecycle.phase == .idle, !drainingOCR, translationTask == nil, liveTask == nil' in s,
'liveGate.finish(work, current: callbacks?.liveCue()' in s,
'lastAttempt != current.id' in s,
'Text(RegionOverlayGuard.marker + " " + model.liveCaption).privacySensitive()' in s,
'URLSession' not in s and 'prepareTranslation(' not in s,
'LINGUABRIDGE_SCK_PROBE' not in Path('LinguaBridge.xcodeproj/project.pbxproj').read_text(),
'screen-capture' not in Path('LinguaBridge/Info.plist').read_text()]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
