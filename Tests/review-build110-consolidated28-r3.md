# Build 110 Consolidated 28 R3 — iOS 27 SDK compatibility repair

R2 (run 50383851516): portable regression shards, standard device and simulator
builds, unsigned candidate verification, portable XCTest, native iOS XCTest
passed. Experimental ScreenCaptureKit build failed; IPA publication was blocked.

## Changes
- Replace the unavailable macOS picker APIs with the documented iOS full-screen
  system picker; retain consent, one-stream lifecycle and media lease.
- Disable microphone/camera controls, reject selected filters enabling either,
  keep capturesAudio false and screen-only output. Restore picker configuration.
- Remove unavailable desktop queueDepth/minimumFrameInterval. Preserve serial
  delivery, one OCR in flight, raster budget and application-side OCR rate limit.
  Device delivery cadence is controlled by iOS; real-device performance remains
  to be validated.
- Compile the real native implementation on iOS devices. On simulators, which
  lack this SDK framework, keep the full experimental app/extension build and
  explicit unsupported-state UI; retain a hard SDK error for missing framework
  in device experimental builds.
- Retain the R2 test-only offline segment context correction; update related
  source assertions and add negative compatibility tests plus admission truth table.
- No production fallback feature, test group, release gate, signing check or
  dependency was removed.

## Local verification
Python engineering tests and additional three compatibility tests passed;
all nine related source-integration scripts' embedded Python guards passed;
all Tests shell scripts parsed successfully. Swift/Xcode are not installed locally.
Fresh cloud regression, device/simulator compilation and native XCTest remain
required. Do not treat simulator compilation as proof of device capture runtime.
