#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift Tests/Build110Stage16F4Smoke.swift -o "$work/smoke"
"$work/smoke"
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift Tests/Build110ClusterDStreamSmoke.swift -o "$work/streamsmoke"
"$work/streamsmoke"
python3 - <<'PY'
from pathlib import Path
s=Path('LinguaBridge/MediaTranslationView.swift').read_text(); l=Path('LinguaBridge/LiveVideoAudio.swift').read_text()
r=s[s.index('  private func run(file:'):s.index('  private func verifyAuthorization(')]
# Playback-clock call sites, counted exactly after Phase 2 (Cluster D).
# LiveVideoAudio.swift displayMS(seconds: player.currentTime().seconds:
#   1. playback ticker caption resync (start ticker loop)
#   2. window-start caption after native seek (window preparation completion)
#   3. fullscreen caption overlay TimelineView
#   4. fullscreen controls TimelineView
# plus one displayMS(seconds: itemTime.seconds site in the PiP frame renderer.
# MediaTranslationView.swift displayMS(seconds: player.currentTime().seconds:
#   1. batch-player caption overlay TimelineView (overlay placement)
#   2. batch-player below-video caption TimelineView (below placement)
#   3. batch-player controls TimelineView
clock='MediaPlaybackClock.displayMS(seconds: player.currentTime().seconds'
checks=[r.index('requireInstalled(')<r.index('if self.plan == nil'),r.index('MediaFileSpeech.authorize()')<r.index('if self.plan == nil'),r.index('MediaFileSpeech.checkAvailability(')<r.index('if self.plan == nil'),r.index('try verifySource(file, stamp: stamp)')<r.index('if self.plan == nil'),r.index('if self.plan == nil')<r.index('recognizeExcerpt('),'let candidate = Plan(' in s and 'launch(candidate)' in s, 'guard plan.authorized() else' in s, 'authorizePart: plan.authorized' in s and 'authorizePart: plan.authorized' in l, 'try Task.checkCancellation(); try verifyAuthorization(plan)' in s, 'MediaTranslationAuthorization.matches(' in s and 'MediaTranslationAuthorization.matches(' in l, 'KeyStore.availableKey(provider)' in s and 'KeyStore.availableKey(provider)' in l, ('cloudConsent: engine.isOnDevice || consentedEngine == engine' in s and 'cloudConsent: resolvedEngine?.isOnDevice == true' in s), l.count(clock)==4 and s.count(clock)==3 and l.count('MediaPlaybackClock.displayMS(')==5 and l.count('MediaPlaybackClock.displayMS(seconds: itemTime.seconds')==1 and 'captionPlacement == .overlay' in s and 'captionPlacement == .below' in s,'player.currentItem === item && item.status == .readyToPlay' in l,'try verifyAuthorization(plan)\n          requestedPosition = nil' in l,'if !skip { _ = try MediaFileSpeech.checkAvailability' in l, 'MediaImportLease' not in l]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
