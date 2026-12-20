#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# R3 §6 (cluster D6b): media metadata validation — group identity is
# limited to audio/video entries with a UUID-form groupID, in-range
# unique partIndex; forged non-media metadata never joins group ops.
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
  Tests/R3D6BMediaMetadataSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/HistoryTools.swift').read_text()
checks = [
  ('media metadata sanitizer', 'sanitizedMediaMetadata' in s or 'sanitizingMediaMetadata' in s),
  ('kind gate before group membership', 'isMediaGroupMember' in s),
  ('group index uniqueness', 'duplicate' in s.lower() or 'unique' in s.lower()),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R3D6B source integration checks (not native runtime)')
PY
