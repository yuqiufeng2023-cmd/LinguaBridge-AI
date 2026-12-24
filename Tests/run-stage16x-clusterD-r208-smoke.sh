#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 - "$work/portable.swift" <<'PY'
from pathlib import Path
import sys
s = Path('LinguaBridge/MediaTranslationView.swift').read_text(); m = Path('LinguaBridge/MediaSubtitle.swift').read_text()
begin = s.index('// CLUSTER-C-PORTABLE-BEGIN')
end = s.index('// CLUSTER-C-PORTABLE-END')
Path(sys.argv[1]).write_text(s[begin:end] + '\n')
PY
swiftc -swift-version 5 -O -strict-concurrency=complete -warnings-as-errors \
  LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift LinguaBridge/HistoryTools.swift \
  "$work/portable.swift" Tests/ClusterD_R208ResumeSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/MediaTranslationView.swift').read_text(); m = Path('LinguaBridge/MediaSubtitle.swift').read_text()
checks = [
  ('manifest persisted at plan freeze', 'persistJobIfNeeded' in s),
  ('cue store in persistent job dir', 'segmentsDirectory(historyID)' in s),
  ('manifest snapshot on chunk commit', 'saveManifestSnapshot' in s),
  ('resume entry wired', 'resumeFromManifest' in s and '继续任务' in s),
  ('abandon entry wired', 'abandonResumable' in s and '放弃任务' in s),
  ('launch scan wired', 'checkForResumable' in s),
  ('completion deletes manifest', 'deleteManifest(historyID)' in s),
  ('reset deletes job dir', 'deleteJob(historyID)' in s),
  ('7-day bound retained', '最长7天' in s),
  ('burn cap retained', 'static let maximumCues = 600' in m and 'static let maximumDurationMS = 1_800_000' in m),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R2-08 source integration checks (not native runtime)')
PY
