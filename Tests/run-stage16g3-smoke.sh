#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -warnings-as-errors LinguaBridge/API.swift Tests/Build110Stage16G3Smoke.swift -o "$work/smoke"
"$work/smoke"
python3 - <<'PY'
from pathlib import Path
b=Path('LinguaBridge/MediaTranslationView.swift').read_text(); l=Path('LinguaBridge/LiveVideoAudio.swift').read_text(); a=Path('LinguaBridge/OfflineTranslation.swift').read_text()
checks=[
'let effectiveOnDevice = engine.requiresOnDeviceSpeech(preference: onDevice)' in b and 'onDevice: effectiveOnDevice,' in b,
'localSpeech: effectiveLocalSpeech, custom:' in l,
'let effectiveLocalSpeech = engine.requiresOnDeviceSpeech(preference: localSpeech)' in l,
'credentialDigest: Data(CryptoKit.SHA256.hash(data: Data(key.utf8))), localSpeech: effectiveLocalSpeech' in l,
'job.hasStarted ? job.usesApple : engineSelection.wrappedValue == FeatureTranslationEngine.appleID' in b,
'resolvedEngine?.isOnDevice == true' in l,
all('仅设备端语音识别' in s for s in (b,l)),
all('MediaFileSpeech.checkAvailability(' in s for s in (b,l)),
'onDevice: plan.onDevice' in b and 'onDevice: plan.localSpeech' in l,
'if onDevice && !recognizer.supportsOnDeviceRecognition' in b and 'request.requiresOnDeviceRecognition = onDevice' in b,
all('requireInstalled(' in s for s in (b,l)),
'case .installed: return' in a,
'if case .apple = plan.engine' in b and 'if case .apple = plan.engine' in l,
'func resume()' in b and 'launch(plan)' in b]
assert all(checks), [i+1 for i,c in enumerate(checks) if not c]
print(f'PASS {len(checks)} source integration checks (not native UI execution)')
PY
