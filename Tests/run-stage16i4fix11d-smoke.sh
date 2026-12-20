#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/{API,MediaSubtitle,PositionedTranslation}.swift Tests/Build110Stage16I4Fix11DSmoke.swift -o "$work/smoke"
python3 - "$work/smoke" <<'PY'
import subprocess,sys
subprocess.run([sys.argv[1]], check=True, timeout=30)
PY
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/API.swift LinguaBridge/MediaSubtitle.swift Tests/Build110ClusterDSeekSmoke.swift -o "$work/seeksmoke"
"$work/seeksmoke"
python3 - <<'PY'
from pathlib import Path
l=Path('LinguaBridge/LiveVideoAudio.swift').read_text(); r=Path('LinguaBridge/RegionLiveVideo.swift').read_text(); p=Path('LinguaBridge/PositionedTranslation.swift').read_text()
a=l[l.index('  func open('):l.index('  private func collectTranscript')]; b=r[r.index('  private func open('):r.index('  private func start()')]
def func_body(src, signature):
  start=src.index(signature); brace=src.index('{', start); depth=0; i=brace
  while i < len(src):
    c=src[i]
    if c=='"':
      if src.startswith('"""', i): i=src.index('"""', i+3)+3; continue
      i+=1
      while i < len(src) and src[i]!='"':
        if src[i]=='\\': i+=1
        i+=1
      i+=1; continue
    if c=='/' and src.startswith('//', i):
      nl=src.find('\n', i); i=len(src) if nl<0 else nl; continue
    if c=='{': depth+=1
    elif c=='}':
      depth-=1
      if depth==0: return src[brace:i+1]
    i+=1
  raise AssertionError('unterminated body: '+signature)
def ordered(body, *needles):
  pos=-1
  for needle in needles:
    nxt=body.find(needle, pos+1)
    if nxt<0: return False
    pos=nxt
  return True
seek=func_body(l, 'func seek(toMS ms: Int)')
stop=func_body(l, 'func stop() {')
interruption=func_body(l, 'func handleInterruptionEnded(shouldResume: Bool)')
controls=l[l.index('private var playbackControls'):l.index('private func togglePiP')]
checks={
 'shared separate metadata domain': all('NativeProviderWait.playbackMetadata.run(timeout: .seconds(120))' in s and 'MediaWorkerGate' not in s for s in [a,b]) and 'static let playbackMetadata = NativeProviderWait(' in p,
 'native file lease retained': all('defer { withExtendedLifetime(retained) {} }' in s for s in [a,b]),
 'audio open commit generation': a.index('try check(id)',a.index('return LiveVideoOpenedAsset')) < a.index('self.access = opened.access'),
 'OCR open commit generation': b.index('guard session == id, lifecycle.permitsWork') < b.index('lease = opened.lease'),
 'user can cancel OCR open': 'Button("取消读取视频") { close();' in r,
 'actual audio ownership unchanged': 'MediaWorkerGate.shared.acquire()' in l[l.index('  func start('):] and 'MediaWorkerGate.shared.acquire()' in r[r.index('  private func start()'):],
 'no failed item progress': 'MediaPlaybackClock.confirmedPosition(seconds: now.seconds, ready: item.status == .readyToPlay' in l,
 'ticker rejects replaced or failed item before transcript': l.index('if player.currentItem !== item || item.status == .failed') < l.index('collectTranscript(through: ms)'),
 'terminal evidence checks identity and ready': 'guard player?.currentItem === item, item.status == .readyToPlay' in l,
 'retry rebuild follows authorization': l.index('guard authorized() else') < l.index('if player.currentItem == nil || player.currentItem?.status == .failed') < l.index('let cacheRun = sessionCache.begin(scope)'),
 # Cluster D: seek assertions are scoped to the seek/stop bodies and pin
 # the exact transition order the MediaSeekState behavior tests drive.
 'seek delegates to MediaSeekState and clears caption': ordered(seek, 'guard durationMS > 0, !opening else { return }', 'let wasDraining = draining', 'let action = seekState.seek(toMS: ms, durationMS: durationMS)', 'resumeContext.clear(); caption = nil; canPlayWithoutCaption = false', 'case .positionSet(let target):', 'setPosition(target)'),
 'seek queued during drain stops worker then consumes via drainCompleted': ordered(seek, 'case .queued(let target):', 'requestedPosition = target; positionMS = target', 'if !wasDraining {', 'stop()', 'seekState.drainCompleted()', 'restartLastStart()'),
 'seek restart stops then restarts only when not draining': ordered(seek, 'case .restart(let target):', 'stop()', 'requestedPosition = target; positionMS = target', 'if draining {', 'seekState.seek(toMS: target, durationMS: durationMS)', 'restartLastStart()'),
 'drain completion consumes queued seek exactly once': ordered(stop, 'seekState.setWorkerRetiring(retiring != nil); seekState.stop()', 'draining = true', 'await retiring.value', 'self.draining = false', 'if case .restart(let target) = self.seekState.drainCompleted() {', 'self.requestedPosition = target; self.positionMS = target; self.caption = nil', 'self.restartLastStart()'),
 'interruption resume preserves queued seek via state machine': ordered(interruption, 'seekState.resumeAfterInterruption(currentPositionMS: positionMS)', 'requestedPosition = target; positionMS = target; restartLastStart()'),
 'seek controls stay usable during playback and drain': controls.count('.disabled(job.opening)')==2 and 'job.seek(toMS: ms)' in controls and 'MediaPlaybackClock.seekPosition(milliseconds: scrubMS, durationMS: job.durationMS)' in controls and '.disabled(job.running' not in controls and '.disabled(job.draining' not in controls and 'job.draining)' not in controls,
 'fullscreen seek reaches the job': 'onSeek: { ms in job.seek(toMS: ms) }' in l,
}
assert all(checks.values()), [k for k,v in checks.items() if not v]
print(f'PASS {len(checks)} source integration checks (not native runtime)')
PY
