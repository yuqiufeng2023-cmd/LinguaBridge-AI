# LinguaBridge AI v0.9.11 Build 110 — Stage 8Z

Base: Stage 8Y source. Version, deployment target (iOS 18), provider choices, permissions and native playback dependencies unchanged.

## Reference research
AFM Screen Translator public README and iOS limitations documentation: https://github.com/Chedrian07/afm-screen-translator and https://github.com/Chedrian07/afm-screen-translator/blob/main/docs/IOS-LIMITS.md describe bounded capture work and target-language/exact-echo suppression. OCRTranslateApp README: https://github.com/limaoswag-wq/OCRTranslateApp describes ReplayKit, Vision, Apple Translation and PiP. Apple's RPBroadcastSampleHandler documentation confirms serialized callbacks: https://developer.apple.com/documentation/replaykit/rpbroadcastsamplehandler . This stage uses independent changes; no third-party source or new dependency imported.

## Production changes
- `RegionCaptureWorkGate` preserves a minimum 0.5 s interval between admitted video callbacks and introduces a 0.25 s cooldown after normal OCR processing returns. This avoids immediately scheduling another expensive OCR after a slow callback. Diagnostic frame callbacks do not execute OCR and retain the prior 0.5 s interval. Resume and start reset the gate. No asynchronous image queue or extra frame retained.
- `RegionCaptureGeometry` validates finite oriented extent coordinates, dimensions (2...8192), origin bounds, matching orientation and crop dimensions before integer conversion and Core Image crop. Original 1280-pixel OCR long-edge cap remains. Invalid crop geometry now reports wrongOrientation rather than unavailable in some cases.
- Shared mailbox reader revalidates the current config after decoding a snapshot, narrowing (not eliminating) the stop/rearm race. Existing session UUID and host-side cancellation checks still required.

## Evidence
New portable test: 172,800 simulated regular callbacks (24 h at 2 Hz), 10,000 simulated slow callbacks (2,500 admitted for the specific 1.5 s workload and 0.5 s input cadence), invalid time/geometry checks. Five targeted previous suites (6C, 8A, 8B, 8K, 8L) passed. Initial 8A invocation omitted API/PositionedTranslation source dependencies; corrected invocation passed. All 25 production Swift files parsed and six shell scripts passed syntax checks. Updated full regression runner but did not run entire suite. Linux tests do not establish native SDK correctness or actual memory/energy performance.

## Limits
No Xcode/iOS SDK compilation, signing, iPhone test, GitHub upload or actual API calls. Slower processing may miss brief subtitles or exceed the existing stable-frame evidence window. This does not enable continuous real OCR + PiP, arbitrary echo prevention, background host translation, or network checkpoint recovery. Existing marker guard remains best-effort, and simultaneous real capture and PiP remain disabled. Next: implement bounded recent-overlay echo policy with carefully scoped translation provenance and test before integrating; verify native extension/host architecture and iOS 18 compatibility. No fixed total duration added.
