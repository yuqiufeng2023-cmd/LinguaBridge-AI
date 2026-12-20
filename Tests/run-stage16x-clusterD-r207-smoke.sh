#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
  Tests/ClusterD_R207MediaPartsSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/HistoryTools.swift').read_text()
checks = [
  ('group metadata fields', 'mediaGroupID' in s and 'mediaPartIndex' in s),
  ('accumulator stamps metadata', 'groupID: baseID, partIndex: index' in s),
  ('atomic group replace', 'replacingMediaGroup' in s),
  ('star migration policy documented', 'cue match' in s.lower() or 'cue-match' in s.lower()),
  ('legacy pattern recognition', 'legacyPartIndex' in s),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R2-07 source integration checks (not native runtime)')
PY
