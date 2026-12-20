#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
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
  "$work/portable.swift" Tests/ClusterB_R306SkipSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
sub = Path('LinguaBridge/MediaSubtitle.swift').read_text()
view = Path('LinguaBridge/MediaTranslationView.swift').read_text()
skip = view[view.index('func skipFailedSpeech()'):]
skip = skip[:skip.index('\n  func update(')]
checks = [
  ('skip intent persisted in manifest', 'pendingSkip' in sub and 'MediaJobSkipIntent' in sub),
  ('restore applies pending skip', 'pendingSkip' in sub[sub.index('static func restore'):]),
  ('skip goes through the transaction', 'MediaJobSkipCommit.commit' in skip),
  ('old two-write skip removed', 'skipped.append(start)' not in skip and 'saveManifestBestEffort()' not in skip),
  ('snapshot carries pending skip', 'manifest.pendingSkip = finished ? nil : pendingSkip' in view),
  ('resume completes pending skip first', 'pendingSkip' in view[view.index('func resume()'):view.index('func resume()') + 600]),
  ('skip completion survives retry', 'pendingSkip != nil' in skip),
  ('abandon reports delete failure', '放弃任务失败' in view),
  ('completion cleanup failure visible', '任务记录清理失败' in view),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R3-06 source integration checks (not native runtime)')
PY
