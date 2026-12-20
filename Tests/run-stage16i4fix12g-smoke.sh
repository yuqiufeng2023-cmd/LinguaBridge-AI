#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift LinguaBridge/HistoryTools.swift Tests/Build110Stage16I4Fix12GSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - "$work/CompareSmoke.swift" <<'PYEXTRACT'
import sys
from pathlib import Path
s=Path('LinguaBridge/Extras.swift').read_text()
Path(sys.argv[1]).write_text('import Foundation\n'+s[s.index('private struct CompareSlot:'):s.index('@MainActor struct CompareView:')]+Path('Tests/Build110Stage16I4Fix12GComparisonSmoke.swift').read_text())
PYEXTRACT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift "$work/CompareSmoke.swift" -o "$work/compare"
"$work/compare"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/Extras.swift').read_text(); p=Path('LinguaBridge/LinguaBridgeApp.swift').read_text()
checks=[p.count('HistoryTools.load(in: .shared)')==2,'try await HistoryIO.shared.commit(next, previous: history)' in p and 'HistoryTools.commit(next, previous: previous, in: self.storage)' in Path('LinguaBridge/HistoryTools.swift').read_text(),'catch is HistoryConflictError' in p,'enqueueHistory { try HistoryTools.mergingNew([e], into: $0) }' in p,'AuthorizedCloudTranslation(provider: provider, key: key, settings: settings)' in s,'credentialRevision: captured.credentialRevision' in s,'submittedContext == comparisonContext' in s,'guard captured == comparisonContext' in s,'guard apply(submitted, r.text) else' in s,'compareLanguages == current' in p,'onChange(of: slots)' in s,'defer { TranslationRunLease.shared.finish(.comparison, id: id); busy = false; cancelling = false; task = nil }' in s,'ContinuousClock.now' in s]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native UI execution)')
PY
