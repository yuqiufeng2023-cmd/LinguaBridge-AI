# Build110 Stage16E-7C — Native capture one-shot offline handoff (experimental, partial migration)

Baseline: Stage16E7B ZIP. Prior 800 manifest entries verified before edits. Experimental compile flag stays off, no changes to Info.plist background modes or default ReplayKit behavior.

## Production changes
- `RegionNativeCaptureProbe.swift`: optional separate opt-in to a one-shot text handoff. Two distinct matching frames, bounded Latin source text (512 UTF-8 bytes), fresh within 4 seconds, no pending Vision job. Atomically consume cue and revoke OCR; single attempt per capture identity. No pixels/audio/disk/third-party network transfer. Diagnostic mode remains status only.
- Pending authorization is invalidated on selection changes, abnormal stop, timeout or inactive/background state. Only after confirmed stop and serial OCR queue drain, with active foreground and fresh text, call an installed-source `TranslationSession`. No automatic downloads or cloud fallback. Uses existing process-wide AppleTranslationCallGate; media lease retained until native call returns. 10 second publication deadline, no second call while draining. Chinese output bounded to 4096 bytes; reject empty, non-CJK or renderer-marker output. Preview clears after 20 seconds, leaving view, inactivity or new capture. No source displayed or history stored. Direct call may hang; timeout invalidates publication but cannot guarantee native call termination.
- `RegionCaptureView.swift`: one-shot option appears only when actual resolved region/broadcast engine is Apple and source/target pair is within the existing 12 combinations. No override to Apple if cloud selected. This is a conservative development step, not real-time background capture translation.
- Add portable test to manual CI; focused SDK check includes exact existing shared gate extracted from its production source. No additional dependency or default functionality removal.

## Verification actually run
- 3615 portable assertions and 16 source integration checks passed (final version). Test compiles API.swift, RegionCaptureChannel.swift, RegionNativeCaptureProbe.swift portable branch. Native ScreenCaptureKit/Translation branch not executed.
- Stage16E7A 3600 + 12 wiring, Stage16E7B 3229 + 16 wiring, Stage16E6 6897 + 10 wiring passed in the preceding regression run. E5 scene compatibility run timed out during combined command; no pass claimed.
- SDK (9), dependency (16), release (20) policy fixture tests passed; not actual SDK. All 26 production Swift files parsed. SDK script blocked by missing xcrun. No Xcode build, simulator, native frame or native TranslationSession execution, remote CI or GitHub push.

## Remaining / acceptance gates
Actual iOS27 SDK typecheck, real frame metadata (strict geometry can reject otherwise valid frames), foreground installed language pack, actual stop and late callback behavior. Continuous background translation, scoped cloud permission, live PiP relay, feedback avoidance, background execution and on-device capture remain unimplemented in the new path. Do not mark A-05/E-01 closed. Keep legacy capture. Stage16F and remaining audits are independent of this native SDK blocker.

## References
- https://developer.apple.com/documentation/translation/translationsession
- https://developer.apple.com/documentation/translation/translationsession/init(installedsource:target:)
- https://developer.apple.com/documentation/translation/translationsession/canrequestdownloads
- https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
