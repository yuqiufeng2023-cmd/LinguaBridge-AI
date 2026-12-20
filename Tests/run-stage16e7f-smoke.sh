#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors -strict-concurrency=complete LinguaBridge/API.swift LinguaBridge/RegionCaptureChannel.swift LinguaBridge/RegionNativeCaptureProbe.swift Tests/Build110Stage16E7FSmoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
import plistlib
s=Path('LinguaBridge/RegionNativeCaptureProbe.swift').read_text(); p=Path('LinguaBridge/RegionCaptureView.swift').read_text(); x=Path('LinguaBridge.xcodeproj/project.pbxproj').read_text()
a=plistlib.loads(Path('LinguaBridge/Info.plist').read_bytes()); b=plistlib.loads(Path('LinguaBridge/Info-SCK-Experimental.plist').read_bytes()); expected=dict(a); expected['UIBackgroundModes']=[*a['UIBackgroundModes'],'screen-capture']; expected['LinguaBridgeExperimentalScreenBackground']=True; expected['NSScreenCaptureUsageDescription']='在实验性区域翻译中捕获您选择的屏幕内容，以便识别并翻译其中的文字。'
checks=[b==expected, 'screen-capture' not in a['UIBackgroundModes'], x.count('LINGUABRIDGE_HOST_INFOPLIST = LinguaBridge/Info.plist;')==2, x.count('INFOPLIST_FILE = "$(LINGUABRIDGE_HOST_INFOPLIST)";')==2, x.count('INFOPLIST_FILE = BroadcastOCR/Info.plist;')==2, 'LINGUABRIDGE_SCK_PROBE' not in x, '@State private var enableBackground = false' in s, 'pendingBackground == enableBackground' in s, 'allowBackground: pendingBackground' in s, 'guard !allowBackground || (Self.backgroundModeAvailable && continuous && UIApplication.shared.isProtectedDataAvailable)' in s, 'guard backgroundCanContinue(now: ProcessInfo.processInfo.systemUptime) else { stop(); return }' in s, 'backgroundHealth.observeFrame(now: now)' in s, 'if continuous { startPolling(id: id) }' in s, 'guard let self, self.lifecycle.ticket == id, self.lifecycle.phase == .running' in s, 'backgroundEntered && backgroundCanContinue(now: now)' in s, 'foreground: liveExecutionAllowed' in s, 'protectedDataWillBecomeUnavailableNotification' in s, 'if !model.polling { model.refreshCount() }' in s, 'appleStillAuthorized: { [store] pair in' in p, 'return RegionDynamicApplePair.resolve(source: source, target: target) == pair' in p, 'cloudStillAuthorized?(cloudAuthorization) == true' in s, ('config.capturesAudio = false' in s and 'config.showsCameraControl = false; config.showsMicrophoneControl = false' in s and 'microphoneEnabled: filter.isMicrophoneEnabled' in s and 'cameraEnabled: filter.isCameraEnabled' in s and 'guard RegionNativeCaptureAdmission.permits(' in s), ('picker.present()' in s and 'presentForCurrentApplication' not in s and 'if stream != nil { invalidate() }' in s), '.onDisappear { cloudPending = nil; cloudConfirmation = false; model.stop() }' in s, 'if !busy { enableBackground = false; pendingBackground = false; showNativePiP = false }' in s, 'AVAudioSession' not in s and 'beginBackgroundTask' not in s, 'foreground: UIApplication.shared.applicationState == .active' in s]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source and plist integration checks (not native runtime)')
PY
