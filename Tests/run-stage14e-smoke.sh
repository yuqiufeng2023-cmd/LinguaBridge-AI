#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift Tests/Build110Stage14ESmoke.swift -o "$work/smoke"
"$work/smoke"
# Static wiring checks are not a SwiftUI runtime test.
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/LinguaBridgeApp.swift').read_text()
p = s[s.index('@MainActor struct TextTranslationPage:'):s.index('@MainActor struct InterpreterView:')]
assert 'Binding(get: { selection == 0 && !showScreenTranslation }' in s
# Five-tab layout: media moved to its own tab; history/offline sheets gate
# page availability. The home gear is now a menu (per-page engine/history),
# not a total-settings sheet, so no showSettings gate remains.
assert 'visible && !showOffline && !showHistory && comparison == nil' in p
assert 'showSettings' not in p
assert 'captured.canAutomaticallySubmit(current: requestContext' in p and p.count('captured.canAutomaticallySubmit(current: requestContext') == 2
assert 'guard accepts(captured, id: id), phase == .active else { return }' in p
assert 'guard accepts(captured, id: id) else { return }\n        result = translated' in p
assert 'if accepts(captured, id: id) && streamPreview != value' in p
assert 'if accepts(captured, id: id) { progress' in p
assert 'if accepts(captured, id: id) { self.error' in p
assert 'guard let captured = confirmationContext, captured.permits(current: requestContext' in p
assert '.onChange(of: pageAvailable)' in p and '.onChange(of: store.current)' in p
assert 'cancelAutomatic(); dismissEditor(); speech.stopPlayback()' in p
assert 'InterpreterInput(value: source' in p and 'TextEditor(text: $source)' not in p
assert 'focused' not in p
assert p.count('TextComposingGuard.permitsAutomatic(composing: sourceComposing)') >= 3
assert 'sourceComposing = composing' in p
submit = p[p.index('private func submit('):p.index('let input = source')]
assert 'dismissEditor()' not in submit and 'focused = false' not in submit
print('PASS Stage14E: 16 static view wiring checks (not runtime UI)')
PY
