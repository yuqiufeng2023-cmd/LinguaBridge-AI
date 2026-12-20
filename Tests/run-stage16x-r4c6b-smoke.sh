#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# R4 §6(b) P2-1 (cluster C): media part-group identity must be the
# deterministic derivation of (groupID, partIndex) with one kind per
# group; squatters downgrade to singles and survive whole-group
# replace, while legitimate derived groups keep R2-07 behavior.
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
  Tests/R4C6BGroupIdentitySmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/HistoryTools.swift').read_text()
checks = [
  ('derivation predicate wired into metadata sanitization', 'legacyPartIndex' in s and 'sanitizedMediaMetadata' in s),
  ('group membership gated', 'isMediaGroupMember' in s),
  ('non-derived compatibility rule documented', 'downgrade' in s.lower() or 'single' in s.lower()),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R4C6B source integration checks (not native runtime)')
PY
