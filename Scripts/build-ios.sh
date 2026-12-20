#!/usr/bin/env bash
# Run on a Mac with Xcode; outputs unsigned artifacts and diagnostics only.
set -euo pipefail
cd "$(dirname "$0")/.."
if ! command -v xcodebuild >/dev/null || ! command -v xcrun >/dev/null; then
  echo 'ERROR: Full Xcode and iOS SDK are required (macOS). No iOS build performed.' >&2
  exit 2
fi
mode=${2:-standard}
case "$mode" in standard|experimental-check) ;; *) echo 'ERROR: invalid build mode' >&2; exit 2 ;; esac
if [[ $# -gt 2 ]]; then echo 'ERROR: too many arguments' >&2; exit 2; fi
out=${1:-"$PWD/build-ios-$(date +%Y%m%d-%H%M%S)"}
mkdir -p "$out"
out=$(cd "$out" && pwd)
# Reject any existing content, including partial package/Payload, derived data,
# hidden files and aborted prior builds. Claim the empty directory exclusively.
# Single exception: CI pre-seeds build-evidence.json into the output directory
# before invoking this script, binding the artifacts to the exact source tree
# that produced them. That one regular file is part of this run's inputs, not
# a stale artifact, so it does not count as mixing old and new output; it is
# preserved untouched (this script never writes or deletes it). Anything else
# alongside it still rejects the directory.
shopt -s nullglob dotglob
entries=("$out"/*)
shopt -u nullglob dotglob
if (( ${#entries[@]} == 1 )) && [[ "${entries[0]}" == "$out/build-evidence.json" && -f "${entries[0]}" && ! -L "${entries[0]}" ]]; then
  entries=()
fi
if (( ${#entries[@]} > 0 )) || ! (set -o noclobber; : > "$out/.build-claimed"); then
  echo 'ERROR: Choose a fresh output directory to avoid mixing old and new artifacts.' >&2
  exit 2
fi
# Simulator dependencies and app targets must use the same host architecture.
# Generic simulator destinations can otherwise build the app for both slices
# while SwiftPM builds only the runner's active slice. Never apply this to iPhoneOS.
sim_arch=$(uname -m)
case "$sim_arch" in arm64|x86_64) ;; *) echo "ERROR: Unsupported simulator host architecture: $sim_arch" >&2; exit 2 ;; esac
printf 'simulator_arch=%s\n' "$sim_arch" | tee "$out/simulator-architecture.txt"
xcodebuild -version | tee "$out/xcode-version.txt"
sdk=$(xcrun --sdk iphoneos --show-sdk-version)
echo "iOS SDK: $sdk" | tee -a "$out/xcode-version.txt"
python3 Scripts/check-ios-sdk.py 2>&1 | tee "$out/sdk-preflight.log"
mode_flags=(LINGUABRIDGE_HOST_INFOPLIST=LinguaBridge/Info.plist LINGUABRIDGE_EXPERIMENTAL_SWIFT_CONDITIONS=)
bundle_flags=(--source-root "$PWD")
if [[ "$mode" == experimental-check ]]; then
  major=${sdk%%.*}
  [[ "$major" =~ ^[0-9]+$ && "$major" -ge 27 ]] || { echo 'ERROR: experimental compile requires iOS 27 SDK' >&2; exit 2; }
  mode_flags=(LINGUABRIDGE_HOST_INFOPLIST=LinguaBridge/Info-SCK-Experimental.plist LINGUABRIDGE_EXPERIMENTAL_SWIFT_CONDITIONS=LINGUABRIDGE_SCK_PROBE)
  bundle_flags+=(--experimental)
fi
printf 'mode=%s\n' "$mode" | tee "$out/build-mode.txt"
# Resolve only the reviewed dependency graph; never silently update a pin.
python3 Scripts/check-build-dependencies.py 2>&1 | tee "$out/dependency-preflight.log"
package_flags=(-clonedSourcePackagesDirPath "$out/source-packages" -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile)
xcodebuild -resolvePackageDependencies -project LinguaBridge.xcodeproj -scheme LinguaBridge "${package_flags[@]}" 2>&1 | tee "$out/package-resolution.log"
python3 Scripts/check-build-dependencies.py --check-checkout "$out/source-packages" 2>&1 | tee -a "$out/dependency-preflight.log"
sim=0
device=0
xcodebuild -project LinguaBridge.xcodeproj -scheme LinguaBridge "${package_flags[@]}" -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' -derivedDataPath "$out/derived-simulator" -resultBundlePath "$out/simulator.xcresult" ARCHS="$sim_arch" ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO "${mode_flags[@]}" build 2>&1 | tee "$out/lingua-simulator.log" || sim=$?
xcodebuild -project LinguaBridge.xcodeproj -scheme LinguaBridge "${package_flags[@]}" -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$out/derived-device" -resultBundlePath "$out/device.xcresult" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO "${mode_flags[@]}" build 2>&1 | tee "$out/lingua-device.log" || device=$?
printf 'simulator=%s\ndevice=%s\n' "$sim" "$device" | tee "$out/build-status.txt"
if [[ $sim -ne 0 || $device -ne 0 ]]; then echo 'ERROR: Build failed; inspect both logs and xcresult bundles.' >&2; exit 1; fi
# Fail closed before publishing if either built product omits its extension,
# privacy manifest, executable or resolved App Group metadata.
sim_bundle=0
device_bundle=0
python3 Scripts/check-release-bundle.py "$out/derived-simulator/Build/Products/Debug-iphonesimulator/LinguaBridge.app" "${bundle_flags[@]}" 2>&1 | tee "$out/simulator-bundle-check.log" || sim_bundle=$?
python3 Scripts/check-release-bundle.py "$out/derived-device/Build/Products/Release-iphoneos/LinguaBridge.app" "${bundle_flags[@]}" 2>&1 | tee "$out/device-bundle-check.log" || device_bundle=$?
printf 'simulator_bundle=%s\ndevice_bundle=%s\n' "$sim_bundle" "$device_bundle" | tee -a "$out/build-status.txt"
if [[ $sim_bundle -ne 0 || $device_bundle -ne 0 ]]; then echo 'ERROR: Bundle validation failed; IPA not generated.' >&2; exit 1; fi
if [[ "$mode" == experimental-check ]]; then
  echo 'Experimental simulator/device compilation and bundle metadata checks completed. No IPA generated; no runtime validation.'
  exit 0
fi
mkdir -p "$out/package/Payload"
cp -R "$out/derived-device/Build/Products/Release-iphoneos/LinguaBridge.app" "$out/package/Payload/"
# Validate a private candidate before publishing the IPA filename.
(cd "$out/package" && zip -qry "$out/ipa-candidate.zip" Payload)
unzip -tq "$out/ipa-candidate.zip" 2>&1 | tee "$out/ipa-isolation.log"
python3 Scripts/check-unsigned-ipa.py "$out/ipa-candidate.zip" --built-app "$out/derived-device/Build/Products/Release-iphoneos/LinguaBridge.app" --source-root "$PWD" 2>&1 | tee -a "$out/ipa-isolation.log"
mv "$out/ipa-candidate.zip" "$out/LinguaBridge_unsigned.ipa"
echo "Unsigned IPA: $out/LinguaBridge_unsigned.ipa (signing and installation not verified)"
