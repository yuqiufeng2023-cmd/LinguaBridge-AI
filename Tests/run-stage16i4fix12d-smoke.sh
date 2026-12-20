#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,LiveProtocol,MediaSubtitle,PositionedTranslation,RegionCaptureChannel}.swift Tests/Build110Stage16I4Fix12DSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
l=Path('LinguaBridge/Live.swift').read_text(); b=Path('BroadcastOCR/SampleHandler.swift').read_text()
checks=[l.count('guard loss.recordTransmitted(frame.count)')==2,'guard loss.recordCaptured(data.count)' in l,'RegionBroadcastRasterBudget.orientationCode(raw.doubleValue)' in b,'raw.uint32Value' not in b]
assert all(checks),checks
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
