#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/PositionedTranslation.swift LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage16E6Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/Speech.swift').read_text(); b=Path('BroadcastOCR/SampleHandler.swift').read_text(); p=Path('LinguaBridge/ScreenshotTools.swift').read_text()
a=s.index('guard let ticket = admission.reserve()'); d=s.index('imageWorker.async',a); e=s.index('admission.release(ticket)',d); f=s.index('continuation.resume(with: result)',e)
checks=[a<d<e<f, 'defer { cancellation.clear() }' in s[d:e], 'onCancel: { cancellation.cancel() }' in s[f:], 'async throws -> UIImage' in s, '?? image' not in s[s.index('static func upright('):s.index('static func positioned(')], 'try await upright(original)' in s, p.count('try await ImageOCR.upright(')==3, 'OCRRasterBudget.positionedAllowed(width: cg.width, height: cg.height)' in s, b.index('RegionBroadcastRasterBudget.allows(')<b.index('CIImage(cvPixelBuffer: buffer)'), b.index('guard ProcessInfo.processInfo.systemUptime - now <= 4',b.index('try VNImageRequestHandler'))<b.index('let raw = Self.diagnosticText(request)')]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks')
PY
