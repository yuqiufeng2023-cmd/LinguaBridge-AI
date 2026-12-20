#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift LinguaBridge/RegionNativeCaptureProbe.swift Tests/Build110Stage16E7CSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionNativeCaptureProbe.swift').read_text(); p=Path('LinguaBridge/RegionCaptureView.swift').read_text(); x=Path('LinguaBridge.xcodeproj/project.pbxproj').read_text()
checks=['@State private var enableTranslation = false' in s, 'enableOCR && enableTranslation ? translationPair : nil' in s, 'resolvedEngine == .apple ? RegionDynamicApplePair.resolve' in p, 'let session = TranslationSession(installedSource:' in s, 'AppleTranslationCallGate.shared.translate(id: work.cue.id' in s, 'session.translate(work.cue.source).targetText' in s, 'URLSession' not in s and 'prepareTranslation(' not in s, 'if !confirmed { clearTranslation() }' in s, 'if self.callbacks?.handoffInvalidated() != false { self.clearTranslation() }' in s, 'stopped: self.lifecycle.phase == .idle && self.stream == nil' in s, 'sampleQueue.async' in s and 'drained: !self.drainingOCR' in s, 'defer { translationTask = nil; releaseOwnership() }' in s, 'if value == .background { model.sceneBackgrounded() }' in s and 'guard backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime) else { stop(); return }' in s, 'translationExpires = now + 20' in s, 'LINGUABRIDGE_SCK_PROBE' not in x, 'screen-capture' not in Path('LinguaBridge/Info.plist').read_text()]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
