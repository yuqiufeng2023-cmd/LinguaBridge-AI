# Stage 16G-2 — Apple offline face-to-face and segmented listening
Baseline: exact Stage16G1 review ZIP; 824 baseline manifest entries verified in preserved Stage16G1 directory. Three production Swift files modified: API.swift, Speech.swift, LinguaBridgeApp.swift. No production file removed.

## Changes
- Persistent independent interpreter engine selection, cloud default unchanged; pack-management sheet initialized with the current language pair. Cloud realtime remains separate and labeled accordingly when Apple is selected. The selected speaker microphone defines the offline speech direction; no text-based language reversal in offline speech mode. This is segmented listening, not native duplex speech-to-speech.
- Before either single or continuous capture, check installed translation pack, task identity, active scene and cancellation. `SpeechController.start` snapshots `requireOnDevice || onDeviceSpeech`, refuses unsupported recognizers before acquiring audio resources, and uses that requirement for every recognition request including rotations. No default/global setting is changed.
- Existing manual, automatic draft, recognized speech, OCR and segment-queue translation paths share an explicit Apple branch, with local text validation and existing Apple worker/pack checking. No cloud API invocation or cloud fallback in that branch; no streaming preview or cloud context use. History attributes actual engine. Cancel, engine switch and result publishing are guarded. Existing spoken playback is retained through system speech synthesis; offline voice availability is not independently proven.
- Added portable policy test and production SpeechController mock cases; workflow invocation added. No new dependency or GitHub push.

## Actual verification
- 20 exhaustive policy assertions, 20 textual wiring checks, 6 added production SpeechController mock assertions; previous five controller PASS groups also passed. Direct test compilation uses portable platform mocks, not iOS Speech or SwiftUI.
- Stage16G1: 515 portable policy assertions and 17 wiring checks passed. Apple feature bridge: all three PASS groups (mock native worker) passed. 55 Python build/dependency/SDK policy tests passed (16+9+10+20).
- All 26 production Swift source files passed syntax parsing; this does not typecheck the iOS UI. No actual Xcode build, microphone, language-pack download, network isolation measurement, hardware route, TTS or native translation test.

## Remaining
- Actual on-device speech language availability and native offline translation must be tested in airplane mode, with installed packs and a usable local system voice. Existing Apple bridge checks installed packs but device behavior is not proven. Cloud realtime is not an Apple offline duplex mode. Independent screenshot/compare sheets retain their own selection. Remaining per-feature Apple coverage, engine attribution and language pack behavior should be checked in 16G-3. Native ScreenCaptureKit continuous translation/PiP remains deferred until the final repair stage per user request.

## References
- https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition
- https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition
- https://developer.apple.com/documentation/translation/languageavailability
- https://developer.apple.com/documentation/translation/translationsession
