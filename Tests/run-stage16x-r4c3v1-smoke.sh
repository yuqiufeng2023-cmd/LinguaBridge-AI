#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# R4 R3-03 P2-2 (cluster C): legacy v1 journal compatibility boundary.
# A v1 journal has no checksum, so a missing staged temp cannot be
# proven by a merely decodable final: that scene quarantines
# (recovery-required, journal/temp/final retained, legacy-specific
# error). Complete v1 scenes still recover; v2 behavior is unchanged.
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
  Tests/R4C3V1JournalSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
store = Path('LinguaBridge/MediaSubtitle.swift').read_text()
checks = [
  ('legacy missing-staging quarantine message present', '旧版' in store and '无法确认' in store),
  ('journal validation remains fail-closed', 'validateJournal' in store and 'stagingRejected' in store),
  ('recovery-required lock exposed', 'isRecoveryRequired' in store and 'attemptRecovery' in store),
  ('v1 compatibility boundary documented', 'v1' in store.lower()),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R4C3V1 source integration checks (not native runtime)')
PY
