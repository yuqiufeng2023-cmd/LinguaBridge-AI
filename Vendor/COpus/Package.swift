// swift-tools-version: 6.0
import PackageDescription

// Vendored Xiph codecs for local Ogg Opus decoding:
// libopus 1.6.1 + libogg 1.3.6 + opusfile 0.12 (HTTP/opusurl excluded).
// Floating-point build; encoder sources retained to avoid link gaps.
// Licenses: BSD-3-Clause style, see COPYING-*.txt in this directory.
let package = Package(
  name: "COpus",
  platforms: [.iOS(.v18)],
  products: [
    .library(name: "COpus", targets: ["COpus"])
  ],
  targets: [
    .target(
      name: "COpus",
      publicHeadersPath: "include",
      cSettings: [
        // Upstream builds add the opus root to the include path
        // (meson opus_includes: '.', 'include', 'celt', 'silk');
        // silk/arm sources include "celt/..." headers via the root.
        .headerSearchPath("opus"),
        .headerSearchPath("opus/include"),
        .headerSearchPath("opus/celt"),
        .headerSearchPath("opus/silk"),
        .headerSearchPath("opus/silk/float"),
        .headerSearchPath("opus/src"),
        .headerSearchPath("ogg/include"),
        .headerSearchPath("opusfile/include"),
        .headerSearchPath("config"),
        .define("OPUS_BUILD"),
        .define("HAVE_CONFIG_H"),
        .define("VAR_ARRAYS"),
        .define("ENABLE_HARDENING"),
        .define("DISABLE_DEBUG_FLOAT"),
      ]
    )
  ]
)
