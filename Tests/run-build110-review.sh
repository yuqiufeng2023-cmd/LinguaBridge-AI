#!/usr/bin/env bash
# Portable review of a frozen snapshot. No Xcode, signing or external services.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift --version
sources=(LinguaBridge/*.swift BroadcastOCR/*.swift)
for file in "${sources[@]}"; do swiftc -frontend -parse -swift-version 5 "$file"; done
echo "PASS Swift syntax: ${#sources[@]} production sources"
scripts=(Tests/*.sh Scripts/*.sh)
for file in "${scripts[@]}"; do bash -n "$file"; done
echo "PASS shell syntax: ${#scripts[@]} scripts"
# Use the checked OpenStep parser and plistlib on every host; Apple's
# plutil is an additional check on macOS, not a Linux dependency.
python3 Scripts/check-build-dependencies.py
if [[ "$(uname -s)" == Darwin ]]; then
  plutil -lint -- LinguaBridge.xcodeproj/project.pbxproj LinguaBridge/{Info.plist,RegionCapture.entitlements,PrivacyInfo.xcprivacy} BroadcastOCR/{Info.plist,RegionCapture.entitlements,PrivacyInfo.xcprivacy}
fi
python3 - <<'PY'
import plistlib, pathlib, re
p = pathlib.Path
pbx = p("LinguaBridge.xcodeproj/project.pbxproj").read_text()
files = list(p("LinguaBridge").glob("*.swift")) + list(p("BroadcastOCR").glob("*.swift"))
assert all(f.name in pbx for f in files)
ids = re.findall(r"^\s*([0-9A-Fa-f]{24}) = \{\s*isa =", pbx, re.M)
assert ids and len(ids) == len(set(ids))
assert set(re.findall(r"IPHONEOS_DEPLOYMENT_TARGET = ([^;]+);", pbx)) == {"18.0"}
for name in ["LinguaBridge","BroadcastOCR"]:
    for filename in ["Info.plist", "RegionCapture.entitlements", "PrivacyInfo.xcprivacy"]:
        assert isinstance(plistlib.loads((p(name)/filename).read_bytes()), dict)
    info = plistlib.loads((p(name)/"Info.plist").read_bytes())
    assert info["CFBundleVersion"] == "110" and info["CFBundleShortVersionString"] == "0.9.11"
print(f"PASS project source names, {len(ids)} unique object IDs, iOS 18.0 target, both v0.9.11 (110)")
PY
swift test --disable-sandbox --scratch-path "$work/swiftpm" -j 2
if [[ ${1:-} == full ]]; then
  bash Tests/run-linux-smoke.sh
else
  for stage in "$@"; do
    echo "RUN Stage $stage"
    case "$stage" in
      9F|9G|9J|9K|9M) bash "Tests/run-stage${stage,,}-smoke.sh"; continue ;;
    esac
    testfile="Tests/Build110Stage${stage}Smoke.swift"
    line=$(grep -F " $testfile -o " Tests/run-linux-smoke.sh)
    # Use the runner's production source list, preserving assertions.
    read -r -a args <<< "${line% -o *}"
    [[ ${args[0]} == swiftc && ${args[-1]} == "$testfile" ]]
    "${args[@]}" -o "$work/smoke"
    "$work/smoke"
  done
fi
echo "PASS portable review $*"
