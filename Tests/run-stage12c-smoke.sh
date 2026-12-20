#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage12CSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionPiPPreview.swift').read_text()
a=s.index('  func memoryWarning() {\n'); b=s.index('  private func dynamicAllowed()',a)
assert 'invalidateCaptionPixels()' in s[a:b] and 'clearRasterCaches()' not in s[a:b]
assert 'dynamicDriver?.memoryWarning()' in s[a:b]
assert 'if dynamicRaster.select(current) { dynamicPages.clear(); videoLayer?.flushAndRemoveImage() }' in s
assert 'dynamicDriver.authorizeDisplay(renderedDynamic, displayedText: rasterText, allowed: allowedDynamic())' in s
assert 'guard validateProbe(), dynamicDriver.visible(allowed: allowedDynamic()) == renderedDynamic' in s
assert 'layer.enqueue(sample); lastPTS = now' in s
print('PASS source integration: purge pixels only; keep cue revocation, per-frame authorization and enqueue clock')
PY
if [[ ${1:-} == full ]]; then
  bash Tests/run-stage12b-smoke.sh full "${2:-$(mktemp -d)}"
fi
