#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift Tests/Build110Stage16E3Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/RegionPiPPreview.swift').read_text()
tick=s[s.index('func tick(foreground:'):s.index('private func renderFault')]
update=s[s.index('private func updateCaptionStyle'):s.index('private struct Raster')]
view=Path('LinguaBridge/RegionCaptureView.swift').read_text()
checks=[tick.index('updateCaptionStyle(')<tick.index('playing, let layer')<tick.index('layer.isReadyForMoreMediaData'), 'replace(with: next' in update and 'flushAndRemoveImage()' in update, all(x not in update for x in ('lastPTS =', 'playing =', 'authorizeDisplay(', 'dynamicPages.clear()')), 'staticRaster.invalidateImage(); liveRaster.invalidateImage(); dynamicRaster.invalidateImage()' in update, s.count('RegionPiPStyleControls { model.tick(foreground: phase == .active) }')==2, '.onChange(of: style) { _, _ in refresh() }' in s, 'if let displayText = currentForegroundDisplay' in view, 'RegionLivePiPPolicy.display(caption: currentCaption, published: captionRenderer.text' in view, 'authorized: foregroundActive && phase == .active && translationEnabled' in view, 'guard playing, videoLayer === layer, generation == currentGeneration' in tick]
assert all(checks), checks
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
