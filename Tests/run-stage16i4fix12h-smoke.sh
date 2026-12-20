#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift Tests/Build110Stage16I4Fix12HSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
p=Path('LinguaBridge/LinguaBridgeApp.swift').read_text(); l=Path('LinguaBridge/Live.swift').read_text()
i=p[p.index('@MainActor struct InterpreterView:'):p.index('struct TextInputView:')]
checks=[]
for src, route in [(i,'interpreterRoute'),(l,'typedRoute')]:
    start=src.index('func sendDraft('); body=src[start:src.index('\n  }',start)]
    checks.extend([
        body.index('draftBaseline = captured.input') < body.index(' = Task {'),
        'draftPreview == captured && draftPreviewRoute == route' in body,
        'draftPreviewRoute = route' in body,
        f'route.permits(current: {route})' in body,
        f'composing: draftComposing, route: {route}' in src,
        f'.onChange(of: {route})' in src,
        'if text != draft {\n      draftPreview = nil; draftBaseline = ""' in src,
        'guard key == autoKey(' in src,
    ])
checks.extend([
    'captureRoute = interpreterRoute' in i,
    'translate(segment.text, up: segment.up, loop: id, expectedRoute: route, committedAt: segment.committedAt)' in i,
    'capturedLocal.name : capturedRemote.name' in i,
    'editorSnapshot: captured, expectedRoute: route' in i,
    'operationID: id, recognizedSpeech: recognizedSpeech, expectedRoute: route' in i,
    'operationID: id, expectedRoute: route)' in i,
    'route.permits(current: interpreterRoute),\n        editorSnapshot' in i,
    'guard typingID == id, !Task.isCancelled, phase == .active, route.permits(current: typedRoute)' in l,
    '(captured.appleOffline || store.configurationWritable)' in p,
    'authorizePart: {\n            accepts(captured, id: id)' in p,
    'authorizePart: {\n          visible && scenePhase != .background && requestID == id && route.permits' in i,
    'authorizePart: {\n            typingID == id && !Task.isCancelled' in l,
    'captionBuffer.beginProvisional(original: captured.input, up: up, requestID: nil)' in i,
    'captionBuffer.appendFinal(original: text, translated: result, up: up)' in i,
    'captionBuffer.setProvisionalTranslated(result, requestID: id)' in i,
    'ScrollViewReader' in i and 'proxy.scrollTo' in i,
    'captionBuffer.clear()' in i,
    'captionBuffer.flipDirections()' in i,
    'SpeechRecognitionTier.allCases' in i and 'tier: recognitionTier' in i,
    'bottom = text' not in i and 'top = ""' not in i,
])
assert all(checks), [n+1 for n,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native UI execution)')
PY
