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
  "$work/portable.swift" Tests/ClusterC_R307StreamingNavSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
view = Path('LinguaBridge/MediaTranslationView.swift').read_text()
store = Path('LinguaBridge/MediaSubtitle.swift').read_text()
checks = [
  ('navigation state type in portable layer', 'struct MediaSegmentNavigationState' in view),
  ('job binds navigation to storedSegmentCount', 'storedSegmentCount: storedSegmentCount' in view),
  ('section gated by navigation state, not shown cues', 'segmentNavigation.isSectionVisible' in view),
  ('old shownCues gate removed', 'if !job.shownCues.isEmpty' not in view),
  ('nav row gated by navigation state', 'segmentNavigation.isNavigationVisible' in view),
  ('previous/next bound to navigation state', 'segmentNavigation.canGoPrevious' in view and 'segmentNavigation.canGoNext' in view),
  ('empty segment note retained', 'showsEmptySegmentNote' in view and '本段暂无字幕' in view),
  ('repair residency counters in production store', 'lastRepairPeakResidentSegments' in store and 'lastRepairSegmentsRead' in store),
  ('repair no longer loads all segments into an array', 'var segments: [[MediaSubtitleCue]]' not in store),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R3-07 source integration checks (not native runtime)')
PY
