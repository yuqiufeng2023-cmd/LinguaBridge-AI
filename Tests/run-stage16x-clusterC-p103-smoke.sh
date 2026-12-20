#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Compile the exact production segment-commit logic extracted between the
# CLUSTER-C-PORTABLE markers in MediaTranslationView.swift.
python3 - "$work/portable.swift" <<'PY'
from pathlib import Path
import sys
s = Path('LinguaBridge/MediaTranslationView.swift').read_text()
begin = s.index('// CLUSTER-C-PORTABLE-BEGIN')
end = s.index('// CLUSTER-C-PORTABLE-END')
Path(sys.argv[1]).write_text(s[begin:end] + '\n')
PY
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
  "$work/portable.swift" Tests/ClusterC_P103SegmentCommitSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/MediaTranslationView.swift').read_text()
checks = [
  ('no cursor-before-flush commit', 'cursorMS = end; pendingEnd = nil' not in s),
  ('chunk commit goes through coordinator', 'try commitChunk(to: end)' in s),
  ('finalization forces flush', 'try commitChunk(to: durationMS)' in s),
  ('finalization gate before finished', s.index('try requireFullyPersisted()') < s.index('finished = true')),
  ('skip intent persists before recording', s.index('intentManifest.pendingSkip = intent') < s.index('state.skipped.append(intent.startMS)') and 'completed.pendingSkip = advanced ? nil : intent' in s),
  ('old flush removed', 'flushCompletedSegments' not in s),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} P1-03 source integration checks (not native runtime)')
PY
