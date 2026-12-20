#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Preserve the handler body verbatim. Substitute the framework types in this
# test binary only. Compile the real channel and exercise its on-disk mailbox.
sed -E '/^import (ReplayKit|Vision|CoreImage|CoreGraphics|ImageIO|CoreMedia|CoreVideo)$/d' \
  BroadcastOCR/SampleHandler.swift > "$work/SampleHandler.swift"
mocks=Tests/Stage11UReplayMocks.swift
flags=(-module-name Stage11UReplay)
if [[ ${REPLAY_ASAN:-0} == 1 ]]; then flags+=(-sanitize=address); fi
if [[ "$(uname -s)" == Linux ]]; then
  printf '#include <openssl/sha.h>\n' > "$work/shim.h"
  printf 'module ReplayOpenSSL [system] { header "shim.h" link "crypto" export * }\n' > "$work/module.modulemap"
  swiftc -I "$work" -swift-version 5 -parse-as-library -D MOCK_CRYPTO -module-name CryptoKit \
    -emit-module -emit-module-path "$work/CryptoKit.swiftmodule" -emit-object "$mocks" -o "$work/CryptoKit.o"
  flags+=(-I "$work" "$work/CryptoKit.o")
fi
swiftc -swift-version 5 LinguaBridge/RegionCaptureChannel.swift "$work/SampleHandler.swift" \
  "$mocks" "${flags[@]}" -o "$work/replay"
mkdir "$work/mailbox"
"$work/replay" "$work/mailbox"
