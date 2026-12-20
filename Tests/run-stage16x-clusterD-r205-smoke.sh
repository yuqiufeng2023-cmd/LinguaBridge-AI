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
  "$work/portable.swift" Tests/ClusterD_R205CrossSegmentSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/MediaTranslationView.swift').read_text()
checks = [
  ('job edit goes through applyEdit', 'MediaCueStreaming.applyEdit(cue, segments: segments, store: cueStore' in s),
  ('old in-place write-back removed', 'cueStore.update(cue)' not in s),
  ('edit display follows target segment', 'displaySegmentIndex = plan.targetIndex' in s),
  ('store opened with segment ranges', 'MediaCueStore(directory: manifestStore.segmentsDirectory(historyID), segmentRanges: segments)' in s),
  ('playback walk-back present', 'while previous >= 0' in s),
  ('fullscreen/PiP share caption box', 'captionBox.text(atMS: ms)' in s),
  ('caption cache widened', 'cacheOrder.count > 4' in s),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R2-05 source integration checks (not native runtime)')
PY
