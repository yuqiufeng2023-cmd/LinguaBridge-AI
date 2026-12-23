#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage16G4Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/ScreenshotTools.swift').read_text();p=Path('LinguaBridge/PositionedTranslation.swift').read_text();a=Path('LinguaBridge/LinguaBridgeApp.swift').read_text()
m=s[s.index('@MainActor struct ScreenshotView:'):s.index('struct ShortcutGuideView:')]; r=s[s.index('@MainActor struct ScreenTranslationView:'):]
# Scope ordering checks to start(data:): another AuthorizedCloudTranslation
# call site now precedes it in the view, so unscoped first-index ordering
# no longer describes the automatic-inbox path.
start=r.index('private func start(data:')
checks={
'no destructive take':'ScreenshotInbox.take' not in s,
'no overwrite':'guard try identity() == nil' in p,
'protected file/marker':p.count('.completeFileProtection')>=3,
'manual OCR before ack':m.index('try await recognize(img, id: id)',m.index('func receive(explicit:'))<m.index('try ScreenshotInbox.acknowledge(ticket)',m.index('func receive(explicit:')),
'manual retry ready':'.onChange(of: inboxReady)' in m and 'attemptedInbox != next.identity' in m,
'auto retry suppressed': 'automaticAllowed && ScreenshotInbox.claimAutomaticAttempt(ticket)' in r and 'ScreenshotInbox.markConfirmedAttempt(ticket)' in r,
'auto pending retained until OCR':r.index('let detected = try await ImageOCR.positioned')<r.index('try ScreenshotInbox.acknowledge(ticket, automatic: true)',r.index('private func start(data:')),
'validate exact ticket before translation and ack only after authorized result':r.index('try !ScreenshotInbox.matchesContents(ticket, automatic: true)',start)<r.index('let request = AuthorizedCloudTranslation',start)<r.index('try ScreenshotInbox.acknowledge(ticket, automatic: true)',start)<r.index('resultRoute = capturedRoute',start),
'payload validated before ack':r.index('let payload = positioned')<r.index('try ScreenshotInbox.acknowledge(ticket, automatic: true)',r.index('private func start(data:')),
'route + key checks':r.count('guard accepts(capturedRoute, key: key, id: id)')>=4 and 'KeyStore.matches(key, provider: p)' in r,
'old overlays hidden':'translations: currentResult && showTranslationOverlay ? translations : [:]' in r and 'currentResult && !result.isEmpty' in r,
'retry after modal closes':'.onChange(of: inboxReady)' in r and '!showCaptureRegion' in r,
'intent acknowledges import only':s.count('some IntentResult & ProvidesDialog')==2 and s.count('截图已送达')==2,
'app shortcut discoverability':'struct LinguaBridgeScreenshotShortcuts: AppShortcutsProvider' in s,
'combined language swap':'TextSnapshotTransition.shouldSchedule' in a and '.onChange(of: snapshot)' in a and 'swapAutoSnapshot = snapshot' in a,
'old per-picker cancellation removed':'.onChange(of: sourceID)' not in a[a.index('@MainActor struct TextTranslationPage:'):a.index('@MainActor struct InterpreterView:')],
}
assert all(checks.values()), [k for k,v in checks.items() if not v]
print(f'PASS {len(checks)} source integration checks (not native UI execution)')
PY
