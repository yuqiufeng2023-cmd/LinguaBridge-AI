# Stage 16F-3 — native media cancellation drain
Baseline: Stage16F2 ZIP. Native Speech request may be finishing/canceling after the result stream ends. The pre-existing global media gate and parent cancellation barriers already cover most app-level worker concurrency, so those protections are retained rather than reimplemented.

## Changes
- MediaFileSpeech recognizes a single result/error within its existing 90-second deadline, cancels the watchdog, then requests native cancellation if not completed. Retains recognizer, scratch file (caller) and parent media lease until native task state is completed. Independent MainActor cleanup task polls every 500 ms, unaffected by parent cancellation. Parent cancellation checked before publication. No time-based unsafe release, no automatic retry. A native service that never completes can still require an app restart; 90 seconds is a result acceptance deadline, not guaranteed end-to-end completion. Actual iOS state transitions require SDK/device testing.
- Batch first-pass translation verifies file stamp before request and before publishing the response. File stamp is not a cryptographic integrity guarantee. Hide skip button while busy/draining. Live audio/video prevents seeking during draining at the job boundary, and both views explain prolonged cleanup and potential unsaved data loss on restart. Original direct playback, import limits, formats, and caption export remain unchanged.
- CI and Linux smoke entries added, no new dependencies. B-03/B-05 partial, E-17/E-22 open. Existing ScreenCaptureKit incomplete path deferred at user's request.

## Verification
- 778 direct production portable assertions using simulated native completion states, including late parent cancellation; 9 textual integration checks. No native Speech runtime.
- Stage16F1 87 and 8 integration; Stage16F2 123 and 14 integration. Stage8R (4,000 concurrent terminal attempts), Stage8X (10,000 mixed release cycles), Stage9D (10,000 dual-child and 20,000 caption cases) passed. Stage9D initial invocation omitted API/PositionedTranslation; corrected dependency list and reran successfully.
- 45 build policy tests (16+9+20); all 26 production Swift source files parsed. No native typecheck, Xcode build, GitHub push, vendor request or device test.

## References
- https://developer.apple.com/documentation/speech/sfspeechrecognitiontaskstate
- https://developer.apple.com/documentation/speech/sfspeechrecognitiontask
- https://developer.apple.com/documentation/avfoundation/avassetexportsession/cancelexport()

## Remaining
Native cancellation acknowledgements and hung services, export/file-provider blocking, explicit resume after unknown billing outcomes, preflight permission/engine plan freezing, and subtitle synchronization. Next: Stage16F-4 (media permission/preflight, subtitle boundaries). Keep original video/region/audio separation, no new decoder.
