#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,LiveProtocol,MediaSubtitle}.swift Tests/Build110Stage16I4Fix12CSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
l=Path('LinguaBridge/Live.swift').read_text(); v=Path('LinguaBridge/LiveVideoAudio.swift').read_text()
checks=[ 'LiveAudioGeometry.supportedRate(input.sampleRate)' in l, 'buffer.format.isEqual(input)' in l, 'LiveAudioGeometry.conversionCapacity(frames: buffer.frameLength' in l, 'AVAudioFrameCount(ceil(' not in l, l.index('LiveAudioGeometry.conversionCapacity(frames: buffer.frameLength') < l.index('captureScratch.acquire(capacity: capacity'), 'MediaPlaybackClock.confirmedPosition(seconds: player.currentTime().seconds' in v, 'MediaPlaybackClock.seekPosition(milliseconds: scrubMS' in v and 'job.seek(toMS: ms)' in v, 'job.setPosition(Int($0))' not in v ]
assert all(checks),checks
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
