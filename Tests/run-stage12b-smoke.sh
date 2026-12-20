#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage12BSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/Speech.swift').read_text()
a=s.index('let result: Result<T, Error> = autoreleasepool')
b=s.index('continuation.resume(with: result)', a)
assert 'defer { cancellation.clear() }' in s[a:b]
assert s.count('OCRPostprocess.compactMap(r.results ?? [], check: cancellation.check)') == 2
assert 'OCRPostprocess.compactMap(observations.enumerated(), check: cancellation.check)' in s
v=Path('LinguaBridge/RegionLiveVideo.swift').read_text()
assert 'else if hasRetainedFrameState { invalidateFrameEvidence() }' in v
assert 'if !hasFreshFrame && hasRetainedFrameState' in v
assert 'frameEvidence.pts != nil || evidenceTicket != nil || preview != nil' in v
assert '250_000_000' in v
print('PASS source integration: pool before continuation, both candidate paths, idle revocation and watchdog interval')
PY
if [[ ${1:-} == full ]]; then
  bash Tests/run-stage12a-smoke.sh full "${2:-$(mktemp -d)}"
fi
