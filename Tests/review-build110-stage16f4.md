# Stage 16F-4 — media preflight, consent, subtitle clock
Baseline: Stage16F3 ZIP; prior manifest checked. No feature removal, dependency addition, native build, real vendor requests or GitHub push.

## Findings and changes
- E-17: batch plan used to be frozen before offline language-pack and speech authorization checks. Construct a candidate plan, hold existing global media gate, commit it only after Apple language-pack (if selected), Speech permission/current recognizer availability/on-device support, file metadata, track/duration and source-stamp checks. Failure before commit leaves settings editable; cancellation keeps prior completed progress. Existing permission prompt is only requested when status is notDetermined. Other views cannot start concurrent work during preflight. Real iOS permission and language support still need testing.
- Batch now explicitly asks consent for the selected cloud/local text provider, like the live media page. Both resolve the same selected engine dynamically against current Store state and compare the entire frozen provider plus the current Keychain value via availableKey (nil for inaccessible/invalid, empty for truly absent). Each new translation request and API subpart checks authorization; new translated results are rechecked before publication. No automatic fallback/replay. Already accepted results remain, requests already sent can be billed; an explicit resume after an unknown outcome may be billed again. Frozen batch config can resume only with original provider/key; restoring original configuration or clearing progress is required if changed. Preferences and language remain intentionally frozen for a batch; future enhancement could offer explicit same-provider key rotation without losing completed cues. The live audio/video view permits starting a new configuration after pausing. The existing direct playback path is unchanged; original source is not copied in live mode.
- E-22: shared MediaPlaybackClock returns nil on unready item, nonfinite/negative/overflow/out-of-duration time. Batch playback and live display use actual native item clock, not a clamped UI checkpoint; native item identity checked for live captions. Half-open cue/window boundaries retained. No claim to fix ASR timestamp jitter, full-screen system overlays, or 100ms polling lag. Existing playback progress and transcript collection semantics not redesigned. Live explicit uncaptioned segment remains supported; later recognition still validates availability.
- Retain 16F-3 drain, 16F-1/2 bounded import, all existing formats and video time limits. ScreenCaptureKit continuous translation/PiP remains deferred by user request.

## Verification
- Stage16F4: 16,029 portable assertions on actual API.swift / MediaSubtitle.swift production policy, including 4,000 native-clock samples x 4, credential changes, unavailable vault, no-key local and offline route. 17 source integration checks (not native UI execution).
- Stage16F1 87 + 8 integration, Stage16F2 123 + 14 integration, Stage16F3 778 + 9 integration passed. Stage7A,7B,7C,7D,10A passed (long 12h/24h timeline, half-open boundaries, midpoint ownership, played-only transcript, cache and export, 20,000 bounded append attempts). 45 mocked build-policy tests (9+16+20) passed; all 26 production Swift files parsed. New Swift test compiles portable API and MediaSubtitle with warnings as errors; native SwiftUI/Speech/AVFoundation code only parsed, not native typechecked.
- CI regression entry added. Manifest/ZIP preservation verified during packaging.

## References
- https://developer.apple.com/documentation/speech/sfspeechrecognizer/authorizationstatus()
- https://developer.apple.com/documentation/speech/sfspeechrecognizer/isavailable
- https://developer.apple.com/documentation/speech/sfspeechrecognizer/supportsondevicerecognition
- https://developer.apple.com/documentation/avfoundation/controlling-the-transport-behavior-of-a-player

## Remaining
Real-device permission and offline pack failure/retry, live/batch cloud configuration change while request is in flight, seek and subtitle timing, native task release, key rotation/resume user experience. Verify actual iOS SDK and full suite before release. E-17/E-22/B-03/E-10 remain partial, not closed. Stage 16G next; deferred native capture supplement before final Stage 16I.
