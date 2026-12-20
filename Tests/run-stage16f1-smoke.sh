#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/MediaSubtitle.swift Tests/Build110Stage16F1Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
import plistlib
s=Path('LinguaBridge/MediaTranslationView.swift').read_text()
p=plistlib.loads(Path('LinguaBridge/PrivacyInfo.xcprivacy').read_bytes())
a=Path('LinguaBridge/MediaSubtitle.swift').read_text()
checks=[('copy uses bounded reads','reader.read(upToCount: limit)' in a and 'fm.copyItem(at: source' not in a),('no-follow open','O_NOFOLLOW | O_NONBLOCK' in a),('shared photo path','MediaImportLease.copy(from: received.file)' in s),('coordinated Files access','NSFileCoordinator().coordinate(readingItemAt: url' in s),('explicit cancellation','checkpoint: cancellation.check' in s and ('cancellation.cancel(); worker.cancel()' in s or ('onCancel: { cancellation.cancel() }' in s and 'Self.importWait.run(timeout: Self.importTimeout)' in s))),('capacity privacy reason',any(e['NSPrivacyAccessedAPIType']=='NSPrivacyAccessedAPICategoryDiskSpace' and 'E174.1' in e['NSPrivacyAccessedAPITypeReasons'] for e in p['NSPrivacyAccessedAPITypes'])),('direct playback unchanged','MediaImportLease' not in Path('LinguaBridge/LiveVideoAudio.swift').read_text() and 'MediaImportLease' not in Path('LinguaBridge/RegionLiveVideo.swift').read_text()),('two hour duration gate','seconds <= Double(MediaSubtitle.maximumDurationMS) / 1000' in s)]
assert all(x[1] for x in checks),[x[0] for x in checks if not x[1]]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
