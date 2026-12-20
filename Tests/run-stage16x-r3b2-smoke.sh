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
  "$work/portable.swift" Tests/ClusterB_R302AuthorizationSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
import re
sub = Path('LinguaBridge/MediaSubtitle.swift').read_text()
api = Path('LinguaBridge/API.swift').read_text()
view = Path('LinguaBridge/MediaTranslationView.swift').read_text()
portable = view[view.index('// CLUSTER-C-PORTABLE-BEGIN'):view.index('// CLUSTER-C-PORTABLE-END')]
cont = view[view.index('private func resumeJob'):]
cont = cont[:cont.index('\n  private func prepareExport')]
resume = view[view.index('func resumeFromManifest'):]
resume = resume[:resume.index('\n  private func segmentLabel')]
checks = [
  ('authorization decision is production code', 'enum MediaJobResumeAuthorization' in sub and 'static func decide' in sub),
  ('resume gates on the decision through the orchestrator', 'MediaResumeOrchestrator.perform' in resume and 'MediaJobResumeAuthorization.decide' in portable),
  ('no automatic consent on continue', not re.search(r'consentedEngine = [^=]', cont) and 'consentedEngine == resolvedEngine' in cont),
  ('explicit re-authorization entry', 'useCurrentConfiguration' in view and '重新授权' in view),
  ('restart with new config entry', '使用新配置重新开始' in view),
  ('snapshot persisted at job start', 'plan.authorizationSnapshot' in view and 'scope: TranslationAPI.credentialScope' in view and 'ensureCredentialRevision' in view),
  ('credential revision minted in credential metadata', 'var revision' in api and 'ensureCredentialRevision' in api),
  ('revision never derived from the key', 'fingerprint(key)' not in api[api.index('func ensureCredentialRevision'):api.index('func ensureCredentialRevision') + 1200]),
  ('honest resume wording', '不会自动改用新配置' in view),
  ('old misleading wording gone', '继续将使用原翻译配置' not in view),
  ('mismatch surfaced to user', 'resumeMismatch' in view and '原翻译配置已变化' in view and 'resumePresentation' in view),
]
assert all(ok for _, ok in checks), [name for name, ok in checks if not ok]
print(f'PASS {len(checks)} R3-02 source integration checks (not native runtime)')
PY
