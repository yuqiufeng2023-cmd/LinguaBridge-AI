#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Reuse 11U framework substitutes without its test entry point.
mocks="$work/ReplayMocks.swift"
# Instrument only the Vision test double, leaving production logic unaltered.
sed -e '/^@main struct ReplaySmoke/,$d' \
  -e 's/{ \[Candidate(string: text)\] }/{ ProbeStats.reads += 1; return [Candidate(string: text)] }/' \
  -e 's/= \[Observation(text: text)\]/= Array(repeating: Observation(text: text), count: ProbeStats.results)/' \
  Tests/Stage11UReplayMocks.swift > "$mocks"
echo '#endif' >> "$mocks"
flags=(-module-name Stage11VReplay)
if [[ ${REPLAY_ASAN:-0} == 1 ]]; then flags+=(-sanitize=address); fi
if [[ "$(uname -s)" == Linux ]]; then
  printf '#include <openssl/sha.h>\n' > "$work/shim.h"
  printf 'module ReplayOpenSSL [system] { header "shim.h" link "crypto" export * }\n' > "$work/module.modulemap"
  swiftc -I "$work" -swift-version 5 -parse-as-library -D MOCK_CRYPTO -module-name CryptoKit \
    -emit-module -emit-module-path "$work/CryptoKit.swiftmodule" -emit-object "$mocks" -o "$work/CryptoKit.o"
  flags+=(-I "$work" "$work/CryptoKit.o")
fi
test_handler() {
  local root=$1 stage=$2
  sed -E '/^import (ReplayKit|Vision|CoreImage|CoreGraphics|ImageIO|CoreMedia|CoreVideo)$/d' \
    "$root/BroadcastOCR/SampleHandler.swift" > "$work/SampleHandler.swift"
  swiftc -swift-version 5 "$root/LinguaBridge/RegionCaptureChannel.swift" "$work/SampleHandler.swift" \
    "$mocks" Tests/Stage11VReplay.swift "${flags[@]}" -o "$work/replay"
  mkdir "$work/mailbox-$stage"
  "$work/replay" "$work/mailbox-$stage" "$stage"
}
# Optional comparison against an independently extracted 11U project.
if [[ -n ${STAGE11U_ROOT:-} ]]; then test_handler "$STAGE11U_ROOT" 11U; fi
test_handler . 11V
