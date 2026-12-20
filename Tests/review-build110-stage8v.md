# LinguaBridge AI v0.9.11 Build 110 — Stage 8V

Base: complete Stage 8U archive. No GitHub push or Xcode/iOS SDK compilation.

## Production changes
- Ordinary SpeechController subscribes to media-services reset notifications, preserves unconfirmed text via the existing interruption path, invalidates the recognition generation, stops playback and recreates the synthesizer/engine. No automatic microphone restart or spoken-text replay. Late utterance/recognition callbacks cannot affect the new session.
- Realtime interpreter handles media-services reset by canceling pending reconnects and current capture, retaining confirmed captions and requiring manual restart. No automatic reversal after reset. Existing gate ownership protection remains.
- Live audio/video job cancels current worker, uses last published playback checkpoint instead of the potentially invalid native clock, keeps transcript and context, replaces the player from the existing asset, and waits for old worker drain before accepting another start. If file loading was interrupted, choose the file again. Native player rebuild is source-reviewed/parsed only; position may differ from actual audible position by a small amount or more during a stall.
- Translation API checks cancellation before transport and after usage accounting; canceled streaming URL errors become CancellationError. The Darwin SSE path explicitly cancels its underlying AsyncBytes task on exit, including early parser/MIME/HTTP rejection. Connection-loss error now warns of possible previous billing. Existing bounded 429/503 and pre-connection retry policy retained; no new automatic request replay. Cancellation cannot guarantee a server did not already process/charge a request, and native URLSession cancellation acknowledgement is not awaited.

## Verification
- API smoke suite, including pre-cancelled task that must never reach URLProtocol.
- Speech controller and locked/live controller suites with platform mocks: reset, preserved partial/confirmed text, stale callbacks, cancellation of queued reconnect, unrelated owner protection. Initial new test variable redeclaration corrected; final rerun passed.
- Existing streaming fixture suite passed; fixture is buffered and does not exercise native AsyncBytes.task.cancel().
- Parsed 25 production Swift files and checked six shell scripts. Test log: build110-stage8v-test.log.

## Remaining / Stage 8W
Device testing required for media-services reset notifications, native audio teardown and playback rebuild, underlying SSE cancellation/drain and actual memory. Full historical smoke suite not rerun. Global engine settings across manual playback resume, native stop acknowledgement and ReplayKit cross-process resources still require audit. No automatic replay of ambiguous requests introduced, but existing bounded server-error retries are not an exactly-once billing guarantee. No extra player engine or duration cap introduced. Keep native playback and speech features separate.
