#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage16E4Smoke.swift -o "$work/smoke"
python3 - "$work/Host.swift" <<'PYHOST'
from pathlib import Path
import sys
v=Path('LinguaBridge/RegionCaptureView.swift').read_text()
predicates=v[v.index('  private var engineID:'):v.index('  private var engineDescription:')] + v[v.index('  private var dynamicPair:'):v.index('  private var canCheckDynamicPacks:')] + v[v.index('  private var activeEngineAuthorized:'):v.index('  private func invalidateDynamicApproval()')]
template=Path('Tests/Stage16E4HostReplay.swift').read_text()
assert template.count('// PREDICATES') == 1
Path(sys.argv[1]).write_text(template.replace('// PREDICATES', predicates))
PYHOST
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift "$work/Host.swift" -o "$work/host"
"$work/host"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
v=Path('LinguaBridge/RegionCaptureView.swift').read_text(); s=Path('LinguaBridge/ScreenshotTools.swift').read_text(); a=Path('LinguaBridge/API.swift').read_text()
checks=[all('AppStorage("'+key+'")' in v and 'AppStorage("'+key+'")' in s for key in ('regionSourceV110','regionTargetV110','regionEngineV110')), 'RegionCaptureView(crop: crop)' in s, 'broadcastRegionEngineV110' in v and 'broadcastFollowsRegionV110' in v, 'IndependentEnginePicker(providers: store.providers, selection: $independentEngineID)' in v, 'dynamicFollowsRegion = true' in v, 'RegionDynamicApplePair.resolve(source: sourceID, target: targetID)' in v, 'dynamicPair == nil || !dynamicAppleAllowed' in v, 'dynamicPair == nil || dynamicProvider == nil' in v, 'dynamicAuthorizationCurrent(config, cloud: cloud)' in v, '(!config.isAppleDynamicDiagnostic || dynamicAuthorizationCurrent(config, cloud: cloud))' in v, 'armed?.language == sourceID, selectedTargetID == targetID' in v, 'pendingCloudTargetID == targetID' in v, 'guard foregroundActive, translationEnabled, activeEngineAuthorized, let armed' in v, 'guard translationGeneration == generation, foregroundActive, translationEnabled, activeEngineAuthorized' in v, 'guard activeEngineAuthorized, RegionTranslationAuthorization.matches' in v, 'KeyStore.availableKey(provider)' in v and 'case .inaccessible, .invalid: return nil' in a, '.onChange(of: sourceID)' in v and '.onChange(of: targetID)' in v, 'ticket.sourceID, target: ticket.targetID' in v]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not SwiftUI runtime)')
PY
