#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift Tests/Build110Stage16G2Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/LinguaBridgeApp.swift').read_text(); p=s[s.index('@MainActor struct InterpreterView:'):s.index('struct TextInputView:')]; a=Path('LinguaBridge/Speech.swift').read_text()
checks=[ '@AppStorage("interpreterAppleOfflineV110")' in p, 'AppleFeatureTranslationHost(translator: appleTranslator)' in p, 'OfflineTranslationView(initial: "", fromID: local.id, toID: remote.id).environmentObject(store)' in p, '.onChange(of: interpreterRoute)' in p and 'offline: appleOffline, configurationAvailable: store.configurationWritable' in p and 'stopContinuous(); speech.stopPlayback(); draftPreview = nil' in p and 'appleTranslator.cancel()' in p, p.count('guard await prepareSpeechRoute(up: up, id: id, offline: offline)')==2, p.count('requireOnDevice: offline')==2, 'if offline { try await appleTranslator.requireInstalled' in p, 'if !appleOffline, let issue = store.current.textModelIssue' in p, 'if streamTranslation && !offline' in p, 'result = try await appleTranslator.translate' in p and '} else {\n        result = try await TranslationAPI' in p, 'model: offline ? "Apple 离线翻译" : p.model' in p, ('let context = loop != nil && !offline\n        ? segmentContext.begin(route: route, source: text, reverse: !up, committedAt: committedAt) : nil' in p and 'if let context {\n        segmentContext.record(work: context.work, target: result, warning: interpreterQualityWarning)' in p), 'InterpreterOfflinePolicy.speechDirection' in p, '(offline == appleOffline || offline), !text.isEmpty' in p, '(offline == appleOffline || offline) else { return }' in p, 'sessionRequiresOnDevice = InterpreterOfflinePolicy.requiresOnDevice' in a, 'if sessionRequiresOnDevice {' in a and 'request.requiresOnDeviceRecognition = true' in a, a.index('guard !sessionRequiresOnDevice || rec.supportsOnDeviceRecognition') < a.index('guard acquireAudio()'), 'let next = try makeRequest(rec)' in a, 'InterpretationModePicker(mode: $mode, onSelect: selectMode)' in p and '截图 / WhatsApp 翻译' not in p and '相册翻译' not in p]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native UI execution)')
PY
bash Tests/run-speech-controller-smoke.sh
