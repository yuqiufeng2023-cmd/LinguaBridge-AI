#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift Tests/Build110Stage16I4Fix12BSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/Speech.swift').read_text(); u=Path('LinguaBridge/ScreenshotTools.swift').read_text(); a=Path('LinguaBridge/LinguaBridgeApp.swift').read_text(); t=Path('LinguaBridge/Settings.swift').read_text()
checks=[s.count('try Self.supportedLanguages(languages, request: r)')==2,'ImageOCRLanguagePolicy.select(selected, supported: supported)' in s,'return ["en-US"]' not in s,'boundingBox.midY * 100' not in s,s.index('guard let box = OCRNormalizedBox')<s.index('let observations = candidates.sorted'),u.count('.boundedPreference(in:')==8,t.count('.boundedPreference(in:')==4,'Int(SafeNumericPreference.font(fontSize))' in t,a.count('SafeNumericPreference.font(fontSize)')==2,'silence: SafeNumericPreference.bounded(segmentSilence' in a,s.count('Float(SafeNumericPreference.bounded(')==2,'geo.size.width * safeSubtitleWidth' in u,'Color.black.opacity(safeSubtitleOpacity)' in u]
assert all(checks), [i for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
