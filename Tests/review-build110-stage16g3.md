# Build 110 Stage 16G-3 — Media offline speech consistency

Baseline: Stage 16G-2 complete ZIP, SHA-256 manifest verified before copying. No vendor calls or native build.

## Confirmed gap and production fixes
- Batch audio/video plans previously froze the raw `onDevice` preference independently of translation engine. Live file playback plans and cache scope did the same with `localSpeech`. Selecting Apple offline with that preference disabled could allow Apple network speech recognition.
- `FeatureTranslationEngine.requiresOnDeviceSpeech(preference:)` reuses existing offline interpreter policy; both media entry points freeze the effective value before launching the work. Live cache identity uses that same value. Old preferences are not overwritten and remain available for other translation engines. The two view controls display an explicit locked on-device mode instead of offering a misleading toggle while Apple is selected. Batch resume uses its frozen plan. Existing recognition capability check rejects unsupported local speech before constructing a request with `requiresOnDeviceRecognition` enabled. No automatic fallback or new network request.
- Existing Apple language-pack preflight remains in both pipelines; existing authorization and result safeguards unchanged. Camera/photo/region OCR paths do not perform speech recognition. System synthesis uses AVSpeechSynthesizer; Apple documents synthesis occurs on device. No change to existing voice selection or fallback; installed voice resources and offline behavior still require device verification.
- Policy intentionally tightens media Apple mode. For users who previously selected offline text translation plus optional online audio recognition, that mixed configuration is no longer available under the Apple offline label; choose another translation engine and explicit recognition preference instead. No media file, existing transcript or cloud preference is erased. ReplayKit preserved and experimental ScreenCaptureKit deferred per user.

## Verification
- Stage16G3: 93 direct production API policy assertions across Apple, explicit/global cloud and local server providers, both saved preference values, and real cache identity equality. 14 source integration checks (not native UI execution).
- Stage16G1: 515 portable policy assertions and 17 integration checks passed.
- Stage16G2: 20 route assertions, 20 integration checks, 6 production request assertions and five previous speech-controller smoke groups with platform mocks passed.
- Stage16F4: 16,029 portable authorization/clock assertions, 17 integration checks passed.
- 55 Python build-policy mutation/fixture tests passed (16 dependency, 9 SDK preflight, 20 release bundle, 10 regression runner); these do not constitute an actual iOS SDK build. All 26 production Swift files parsed; API.swift compiled directly with the new and previous portable smoke tests. Native media UI and recognizer branches only syntax/static checked here.
- CI stage16g3 smoke added to first regression shard. No added dependency, no GitHub upload.

## Sources
- https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition
- https://developer.apple.com/documentation/Speech/SFSpeechRecognizer/supportsOnDeviceRecognition
- https://developer.apple.com/documentation/avfoundation/speech-synthesis

## Remaining
- Real iOS speech recognition (including authorization and locale support), language packs, voices and airplane-mode tests; no assertion of fully offline full-duplex native simultaneous interpreting. No new framework migration in this stage. Other still-open 16G audit topics (shortcuts/screenshot queue, configuration attribution and language swapping) should be reviewed before 16H; ScreenCaptureKit continuous translation/PiP remains deferred until the end. No formal Xcode compile, real provider requests or signing.
