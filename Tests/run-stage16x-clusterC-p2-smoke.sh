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
  "$work/portable.swift" Tests/ClusterC_P2StreamingSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s = Path('LinguaBridge/MediaTranslationView.swift').read_text()
checks = [
  ('no full-timeline loadAll in job paths', 'loadAll()' not in s),
  ('allCues materialization removed', 'allCues' not in s),
  ('finalization validates streamed', 'cueSource().validate(durationMS: total' in s),
  ('export streams to temp file', 'MediaCueStreaming.export(' in s and 'MediaSubtitleDocument(fileURL: url)' in s),
  ('document is file-backed', 'FileWrapper(url: fileURL' in s),
  ('playback uses windowed source', 'source: try job.cueSource()' in s and 'MediaWindowedCaptionBox' in s),
  ('burn refuses before materializing', 'guard totalCount <= limit else { throw MediaSubtitleError.tooManyCues }' in s),
  ('history saves all segments', 'historyEntries()' in s and 'recordMediaEntries(entries)' in s),
  ('segment browsing wired', 'job.showSegment(' in s and 'job.shownCues' in s),
  ('7-day bound copy retained', '最长7天' in s),
  ('per-segment bound copy retained', '每2小时一段' in s),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} P2 source integration checks (not native runtime)')
PY
