#!/usr/bin/env bash
# Real simulator XCTest; never report portable policy tests as native execution.
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v xcodebuild >/dev/null || ! command -v xcrun >/dev/null; then
  echo 'ERROR: Full Xcode and an installed iOS simulator are required. No native tests performed.' >&2
  exit 2
fi
out=${1:?Specify a fresh native-test output directory}
mkdir -p "$out"
out=$(cd "$out" && pwd)
shopt -s nullglob dotglob
entries=("$out"/*)
shopt -u nullglob dotglob
if (( ${#entries[@]} > 0 )) || ! (set -o noclobber; : > "$out/.test-claimed"); then
  echo 'ERROR: Native tests require a fresh output directory.' >&2; exit 2
fi
# Simulator dependencies and app targets must use the same host architecture.
# Generic simulator destinations can otherwise build the app for both slices
# while SwiftPM builds only the runner's active slice. Never apply this to iPhoneOS.
sim_arch=$(uname -m)
case "$sim_arch" in arm64|x86_64) ;; *) echo "ERROR: Unsupported simulator host architecture: $sim_arch" >&2; exit 2 ;; esac
printf 'simulator_arch=%s\n' "$sim_arch" | tee "$out/simulator-architecture.txt"
xcodebuild -version | tee "$out/xcode-version.txt"
xcrun simctl list devices available -j > "$out/devices.json"
# Select an available iPhone on the newest installed iOS >=18; allow explicit UDID via env.
udid=$(python3 - "$out/devices.json" "${LINGUABRIDGE_SIMULATOR_UDID:-}" <<'PY'
import json,re,sys
choices=[]
for runtime,devices in json.load(open(sys.argv[1]))['devices'].items():
    match=re.search(r'\.iOS-(\d+(?:-\d+)*)$',runtime)
    if not match: continue
    version=tuple(map(int,match[1].split('-')))
    if version[0]<18: continue
    for d in devices:
        if d.get('isAvailable') and d.get('name','').startswith('iPhone') and (not sys.argv[2] or d.get('udid')==sys.argv[2]):
            choices.append((version,d.get('state')=='Booted',d['name'],d['udid']))
if not choices: sys.exit('No eligible iPhone simulator; native test gate blocked')
print(max(choices)[-1])
PY
)
printf '%s\n' "$udid" | tee "$out/destination.txt"
python3 Scripts/check-build-dependencies.py 2>&1 | tee "$out/dependency-preflight.log"
flags=(-clonedSourcePackagesDirPath "$out/source-packages" -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)
xcodebuild -resolvePackageDependencies -project LinguaBridge.xcodeproj -scheme LinguaBridge "${flags[@]}" 2>&1 | tee "$out/package-resolution.log"
python3 Scripts/check-build-dependencies.py --check-checkout "$out/source-packages" 2>&1 | tee -a "$out/dependency-preflight.log"
xcodebuild -project LinguaBridge.xcodeproj -scheme LinguaBridge "${flags[@]}" -configuration Debug -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$out/derived-tests" -resultBundlePath "$out/native-tests.xcresult" -parallel-testing-enabled NO -only-testing:LinguaBridgeNativeTests ARCHS="$sim_arch" ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_LOCAL_EXECUTION_IDENTITY="Ad Hoc" test 2>&1 | tee "$out/native-tests.log"
# Local ad-hoc signing is restricted to this simulator-only command. No certificate,
# provisioning profile, or developer team is supplied. Real Keychain tests remain mandatory.
# Guard against an empty/no-op test selection. xcresult stays the primary evidence.
python3 Scripts/native-test-gate.py NativeTests/ProductionModuleTests.swift "$out/native-tests.log"
echo 'Native iOS simulator XCTest completed; hardware and UI interaction remain unverified.'
