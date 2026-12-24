#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Compile the exact production streaming logic extracted between the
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
  "$work/portable.swift" Tests/ClusterC_R303JournalSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
view = Path('LinguaBridge/MediaTranslationView.swift').read_text()
store = Path('LinguaBridge/MediaSubtitle.swift').read_text()
checks = [
  ('job publishes recovery-required state', 'cueStoreRecoveryRequired' in view),
  ('recovery retry entry wired', 'retryCueStoreRecovery' in view and '重试恢复' in view),
  ('recovery failure presented to user', '字幕存储恢复未完成' in view),
  ('cue source attempts recovery before export/play/history', 'attemptRecovery' in view),
  ('edit catch refreshes recovery state', view.count('refreshCueStoreRecoveryState') >= 3),
  ('playback disabled while recovery-required', '字幕存储恢复后可播放。' in view and view.count('cueStoreRecoveryRequired') >= 6),
  ('export disabled while recovery-required', '.disabled(job.cueStoreRecoveryRequired)' in view),
  ('history save disabled while recovery-required', '!job.canSave || job.cueStoreRecoveryRequired' in view),
  ('edit entry disabled while recovery-required', '编辑字幕及时间' in view and '.disabled(job.cueStoreRecoveryRequired)' in view),
  ('store exposes recovery state', 'isRecoveryRequired' in store and 'attemptRecovery' in store),
  ('journal read is fail-closed (no try? decode)', 'try? JSONDecoder().decode(Journal.self' not in store),
  ('journal carries transaction verification', 'transactionID' in store and 'checksum' in store),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R3-03 source integration checks (not native runtime)')
PY
