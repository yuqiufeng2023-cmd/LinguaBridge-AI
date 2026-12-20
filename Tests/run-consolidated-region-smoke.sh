#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift Tests/Build110Consolidated7RegionSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - "$work/ClusterDRegion.swift" <<'PY'
import sys
from pathlib import Path
def slice_between(path, begin, end):
  src = Path(path).read_text()
  return src[src.index(begin):src.index(end) + len(end)]
tracker = slice_between('LinguaBridge/RegionPiPPreview.swift',
  '// MARK: - ClusterD pure PiP playback tracker (extracted by region smoke)',
  '// MARK: - ClusterD pure PiP playback tracker end')
support = slice_between('LinguaBridge/RegionCaptureView.swift',
  '// MARK: - ClusterD pure cross-app support text (extracted by region smoke)',
  '// MARK: - ClusterD pure cross-app support text end')
Path(sys.argv[1]).write_text(tracker + '\n' + support + '\n' + Path('Tests/Build110ClusterDRegionSmoke.swift').read_text())
PY
swiftc -swift-version 5 -strict-concurrency=complete -warnings-as-errors LinguaBridge/RegionCaptureChannel.swift "$work/ClusterDRegion.swift" -o "$work/clusterdsmoke"
"$work/clusterdsmoke"
python3 - <<'PY'
import plistlib, re
from pathlib import Path
project=Path('LinguaBridge.xcodeproj/project.pbxproj').read_text()
assert project.count('com.apple.ApplicationGroups.iOS = { enabled = 1; };') == 3
assert re.findall(r'REGION_CAPTURE_GROUP = ([^;]+);',project) == ['group.com.linguabridge.ai.interpreter']*6
for path in ('LinguaBridge/RegionCapture.entitlements','BroadcastOCR/RegionCapture.entitlements'):
    assert plistlib.loads(Path(path).read_bytes())['com.apple.security.application-groups']==['$(REGION_CAPTURE_GROUP)']
for path in ('LinguaBridge/Info.plist','LinguaBridge/Info-SCK-Experimental.plist','BroadcastOCR/Info.plist'):
    assert plistlib.loads(Path(path).read_bytes())['RegionCaptureGroup']=='$(REGION_CAPTURE_GROUP)'
handler=Path('BroadcastOCR/SampleHandler.swift').read_text()
view=Path('LinguaBridge/RegionCaptureView.swift').read_text()
assert handler.count('callbacks.lifecycle {')==4 and handler.count('callbacks.frame {')==1
assert handler.count('finishBroadcastWithError(')==1
assert 'catch RegionMailboxLockError.timedOut' in handler and 'mailboxContention.shouldStop(at:' in handler
assert 'lockWait: 0.5' in handler and 'pendingPausedPublication' in handler
assert 'switch channel.claimResult(' in handler
assert 'pendingPausedPublication.isDue(at: now)' in handler
assert 'if !ended && pendingPausedPublication.pending { publish(.paused, lockWait: 0.5) }' in handler
assert 'captionRenderer.suppressDisplay(owner: owner)' in view
assert 'lockWait: 1.0' in handler
assert 'priorChannel.publishTerminal(for: priorSession' in handler
assert handler.index('endSession()',handler.index('private func terminateSession')) < handler.index('priorChannel.publishTerminal')
assert view.count('channel.arm(config, requireAbsent: true)')==2
assert '返回屏幕翻译页仍可使用截图区域翻译或本机视频区域翻译' in view
assert all('RegionCaptureChannel.sharedContainer' in src for src in (handler,view))
channel=Path('LinguaBridge/RegionCaptureChannel.swift').read_text()
assert 'while lifecycleOrder.first != ticket { admission.wait() }' in channel
assert 'lifecycleOrder.removeFirst()' in channel and 'admission.broadcast()' in channel
assert channel.index('try protectedStage.setResourceValues(resources)') < channel.index('rename(source, target)')
assert 'try rootConfig.setResourceValues(resources)' in channel
publication=handler[handler.index('private func publish(_ state:'):handler.index('private func finish(_ message:')]
assert publication.index('guard try channel.publishResult(') < publication.index('resetObservations()') < publication.index('mailboxContention.reset()')
assert 'finish("共享字幕通道未接受本次快照，采集已停止，请重新准备")' in publication
result=channel[channel.index('private func publishUnlocked'):channel.index('private func feedbackURL')]
assert 'else { return false }' in result and result.count('return false') == 2
assert 'if previous == safe { return true }' in result
assert result.index('try writeMailbox(safe, to: url)') < result.rindex('return true')
assert 'guard try publishUnlocked(.init(id: expected.id' in channel
assert 'guard validateSession() else { return }\n      // At most two retry' in handler
# Cluster D: host cross-app state follows the real PiP lifecycle.
pip=Path('LinguaBridge/RegionPiPPreview.swift').read_text()
assert 'playing: true, sessionExists:' not in view
assert 'playing: pipPlayback.isFlowing' in view and 'ended: crossAppEnded || pipPlayback.terminated' in view
assert view.count('onPlaybackChange: { pipPlayback = $0 }')==3
assert 'onDismiss: { pipPlayback = RegionPiPPlaybackTracker() }' in view
for event in ('.prepared','.didStart','.setPlaying(playing)','.userPause','.userResume','.closed'):
  assert f'playbackTracker.apply({event})' in pip, event
assert 'playing: playbackTracker.playing' in pip
assert '.onChange(of: model.playbackTracker)' in pip
# Cluster D: supported language range is stated in the UI, and the
# unsupported-pair path explains itself instead of failing silently.
assert 'Text(RegionCrossAppSupportText.supportRange)' in view
assert 'RegionCrossAppSupportText.unsupported(sourceName: regionLanguageName(sourceID), targetName: regionLanguageName(targetID))' in view
assert view.count('RegionCrossAppSupportText.unsupported(')==2
print('PASS C7: shared App Group project/entitlements/Info consistency and callback integration (not native signing)')
PY
