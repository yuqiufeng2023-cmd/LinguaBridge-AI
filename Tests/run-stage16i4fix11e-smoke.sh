#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,PositionedTranslation}.swift Tests/Build110Stage16I4Fix11ESmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
r=Path('LinguaBridge/RegionLiveVideo.swift').read_text()
p=Path('LinguaBridge/PositionedTranslation.swift').read_text()
checks={
 'bind scan to original item': 'scanItem = item; playbackEpoch = epoch' in r,
 'ready only for matching item': 'player?.currentItem === item' in r and 'return item.status == .readyToPlay' in r,
 'freshness requires ready item': 'guard phase == .active, hasReadyPlaybackItem' in r,
 'frame completion requires ready item': r.count('epoch.permits(sampleTicket), hasReadyPlaybackItem, player.timeControlStatus == .playing') >= 5,
 'revoke failed or replaced item': 'guard player.currentItem === item, item.status != .failed' in r,
 'preview and caption authorization': 'if let preview, hasFreshFrame, configurationStillAuthorized' in r and 'let configured = active && hasFreshFrame && configurationStillAuthorized' in r,
 'keychain inaccessible distinguished from absent': 'guard store.configurationWritable, let cloud, let key = KeyStore.availableKey(provider)' in r and 'KeyStore.get(provider)' not in r,
 'revalidate config before new scan iteration': 'guard configurationStillAuthorized else' in r,
 'rate limit only video admission': 'gate.nextVideoRequest(cloud: isCloud, uptime:' in r and 'if case .cloud = engine { isCloud = true }' in r,
 'seek does not reset rate': 'frameEvidence.reset(); evidenceTicket = nil; observeSubtitle("")' in r,
 'stop clears scan identity': r.count('scanItem = nil') >= 2,
 'old request remains stale': 'if strictRevision && !current { return false }' in p,
}
assert all(checks.values()), [k for k,v in checks.items() if not v]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
