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
  "$work/portable.swift" Tests/ClusterD_R206HistoryNoteSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/MediaTranslationView.swift').read_text()
button = s[s.index('Button("保存文字到历史记录")'):]
checks = [
  ('keepHistory checked before building entries', button.index('store.keepHistory') < button.index('job.historyEntries()')),
  ('confirm bound to revision', 'job.confirmHistorySave(revision: revision)' in button),
  ('failure path wired', 'job.failHistorySave(revision: revision' in button),
  ('history-off path wired', 'job.noteHistoryUnavailable()' in button),
  ('old markSaved removed', 'markSaved' not in s),
  ('note derived from save state', 'historySave.note(maximumCuesPerEntry:' in s),
  ('no premature saved note', 'historyNote = entries.count > 1' not in s),
  ('edit clears save state', 'historySave.noteEdited()' in s),
  ('button disabled while saving', 'job.historySave.isSaving' in button),
  ('begin on entry build', 'historySave.begin(revision: saveRevision)' in s),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R2-06 source integration checks (not native runtime)')
PY
