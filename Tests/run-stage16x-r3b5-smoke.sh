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
  "$work/portable.swift" Tests/ClusterB_R305ManifestSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
import re
sub = Path('LinguaBridge/MediaSubtitle.swift').read_text()
api = Path('LinguaBridge/API.swift').read_text()
view = Path('LinguaBridge/MediaTranslationView.swift').read_text()
checks = [
  ('manifest validator wired into load', 'MediaJobManifestValidator' in sub and 'try MediaJobManifestValidator.validate' in sub),
  ('restore validates before reconciling', sub.count('MediaJobManifestValidator.validate') >= 2),
  ('removeSegmentFiles throws', 'func removeSegmentFiles(_ jobID: UUID, fromIndex: Int, segmentCount: Int) throws' in sub),
  ('deleteJob throws', 'func deleteJob(_ jobID: UUID) throws' in sub),
  ('deleteManifest throws', 'func deleteManifest(_ jobID: UUID) throws' in sub),
  ('segment count reconciled after restore', 'cueStore.segmentCount == durable' in sub),
  ('view surfaces delete failures', 'deleteJob' in view and '删除失败' in view),
  ('snapshot rebuilds segment records', 'MediaJobRestore.segmentRecords(manifest: manifest, store: manifestStore)' in view),
  ('finished snapshot stays valid', 'manifest.windowCues = finished ? [] : cues' in view),
  ('no swallowed manifest deletes in view', 'try? manifestStore.deleteJob' not in view and 'try? manifestStore.deleteManifest' not in view),
]
# The validator's scene / provider-mode raw sets must mirror API.swift.
scene_cases = re.search(r'enum Scene: String, CaseIterable, Identifiable \{\s*case ([^\n]+)', api).group(1)
scene_raws = sorted(c.strip() for c in scene_cases.split(','))
mode_cases = re.search(r'enum Mode: String, Codable, CaseIterable, Sendable \{\s*case ([^\n]+)', api).group(1)
mode_raws = sorted(c.strip() for c in mode_cases.split(','))
checks.append(('scene raw set mirrors API.swift', all(f'"{r}"' in sub for r in scene_raws)))
checks.append(('provider mode raw set mirrors API.swift', all(f'"{r}"' in sub for r in mode_raws)))
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R3-05 source integration checks (not native runtime)')
PY
