#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift Tests/Build110Stage16I4Fix12ASmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
sources={p.stem:p.read_text() for p in Path('LinguaBridge').glob('*.swift')}
assert not any('KeyStore.get(' in s for s in sources.values())
for file,count in [('LiveCameraScanner',1),('LinguaBridgeApp',2),('ScreenshotTools',1),('Live',1)]:
 assert sources[file].count('KeyStore.requireAvailableKey(')==count, file
assert sources['RegionCaptureView'].count('key: KeyStore.availableKey(provider)')>=4
assert 'guard let key = KeyStore.availableKey(p)' in sources['Live']
assert 'guard let textKey = useFixedLanguage ? (textProvider.isAppleFoundationModels ? "" : KeyStore.availableKey(textProvider))' in sources['Live']
assert 'guard let effective = isApple ? Optional("") : (entered.isEmpty' in sources['Settings']
assert sources['Extras'].count('key: KeyStore.availableKey($0)')==2
print('PASS 10 source integration checks (not native runtime)')
PY
