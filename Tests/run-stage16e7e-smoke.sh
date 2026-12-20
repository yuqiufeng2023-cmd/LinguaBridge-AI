#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors -strict-concurrency=complete LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift LinguaBridge/RegionNativeCaptureProbe.swift Tests/Build110Stage16E7ESmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionNativeCaptureProbe.swift').read_text(); p=Path('LinguaBridge/RegionCaptureView.swift').read_text(); a=Path('LinguaBridge/API.swift').read_text()
callbacks=s[s.index('private final class RegionNativeProbeCallbacks'):s.index('@MainActor final class RegionNativeCaptureProbe')]
checks=[
'cloudPending == ticket' in s, 'cloudStillAuthorized(ticket)' in s, 'cloud: ticket, cloudStillAuthorized:' in s,
'let id = cloud?.sessionID ?? UUID()' in s, 'lifecycle.ticket == cloudAuthorization.sessionID' in s,
'cloud.translateBound(work.cue.source, sessionID: work.cue.sessionID' in s,
'!Task.isCancelled && self.livePermits(work)' in s, 'admission.admit(cloud: cloud, now: now)' in s,
'cloudAuthorization = nil; cloudStillAuthorized = nil' in s,
'cloudStillAuthorized: { [store] ticket in' in p, 'KeyStore.availableKey(provider)' in p,
'let defaults = UserDefaults.standard' in p, 'ticket.matches(sessionID: ticket.sessionID, sourceID: source, targetID: target, provider: provider, key: key)' in p,
'guard binds(sessionID: sessionID, sourceID: sourceID, targetID: targetID)' in a, 'let from = sources[sourceID], let to = targets[targetID]' in a, 'Language.all' not in s,
'cloud.translateBound' not in callbacks and 'URLSession' not in callbacks and 'Data.write' not in callbacks,
'if value == .background { model.sceneBackgrounded() }' in s and 'guard backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime) else { stop(); return }' in s, 'LINGUABRIDGE_SCK_PROBE' not in Path('LinguaBridge.xcodeproj/project.pbxproj').read_text(),
'screen-capture' not in Path('LinguaBridge/Info.plist').read_text()]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
