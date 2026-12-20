# Stage 16D-6 — system speech segmentation and capture liveness

Baseline: Stage16D5 review ZIP (755 original files, all 754 SHA-256 manifest entries verified). No dependency change, real service call, GitHub upload or Xcode build.

## Production changes
- `SpeechController` previously treated unchanged partial transcription as silence. A per-recording, lock-protected activity monitor now examines actual mic tap PCM, without retaining or filtering audio. Auto-segmentation requires measured consecutive low-peak audio duration AND unchanged nonempty transcript for the selected silence interval, with a recent capture callback. Unknown/nonfinite formats are not quiet; capture gaps reset accumulated quiet. A very conservative peak threshold (Float32 <=0.001, Int16 <=32) reduces risk of losing quiet speech but can delay segmentation in noisy surroundings. The original 45-second continuous request limit remains. This is a conservative quiet detector, not professional VAD. Native recognition can still return final on its own.
- Both one-shot and continuous system speech paths use a 250ms watchdog: >=4s without mic audio interrupts capture, retains unconfirmed draft and does not submit it. >=20s with no text progress and evidence of nonquiet audio displays advisory warning, not a forced stop, retry or translation. Real text progress clears only that warning. Continuous UI displays the warning without hiding existing queue messages.
- Empty interim results do not erase nonempty partial text. Unexpected empty final preserves unconfirmed text for manual review rather than submitting it automatically. Intentional-stop salvage retains existing warning semantics. Old recognition finalization failure with no text but unsent handoff PCM can continue with the unsent tail only (no replay of previous request); explicitly warn about missing text. Both ordinary and rotating stop defer completion until admitted mic callbacks drain; final before ordinary drain warns of possible incomplete ending. Drain timeout does not leave a permanently waiting controller.
- CI regression entry added; test-only Apple audio stubs now support synthetic Float32 and Int16 fixtures. No change to native OpenAI/Gemini locked realtime modes in this patch.

## Verification
- Final Stage16D6: 255 assertions passed, exact production SpeechController extracted and compiled with synthetic Apple API objects. Includes 100 active-audio stagnant-text iterations, measured quiet duration, low peaks and nonfinite Float32, Int16 boundaries, capture gap, watchdog both modes, advisory stall, empty callback, ordered handoff, unsent tail after error/timeout path, ordinary final-before-drain. No native device recognition or actual capture timer latency proven.
- Existing SpeechControllerSmoke: all 5 PASS groups. Stage16D5: 188 assertions passed (simulated native audio lifecycle). Four Python policy suites: 55 tests passed. 25 production Swift files parsed successfully. Actual iOS SwiftUI/type checking remains pending.
- Full prior live regression matrix not rerun this round; Live.swift and LiveProtocol.swift unchanged. Baseline retained and source archive integrity checked separately.

## References
- https://developer.apple.com/documentation/speech/sfspeechaudiobufferrecognitionrequest/endaudio%28%29
- https://developer.apple.com/documentation/speech/sfspeechrecognitionresult
- https://developer.apple.com/documentation/avfaudio/avaudiopcmbuffer/floatchanneldata
- https://developer.apple.com/documentation/avfaudio/avaudiopcmbuffer/int16channeldata

## Remaining
- Calibrate actual quiet threshold and noisy-environment segmentation, verify native Float32/interleaved capture, stop/drain and automatic final timing, and real Italian speech. Existing 45s limit can still split long utterances. Router lock around external append (B-09) not redesigned. C-06, C-08 and C-13 remain open for device tests; on-device recognition is only guaranteed when the user's on-device-only setting is enabled and supported. Stage16D7 playback-mode parallel capture remains an explicit open issue from C-03 and is next. Do not equate fixture tests with device behavior.
