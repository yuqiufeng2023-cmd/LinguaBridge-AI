# Stage 11Q device checklist (not run)
- Build app and extension on macOS/Xcode. Test approved foreground region OCR with Italian/English to Chinese, Apple and cloud engines.
- Measure end-to-end latency and energy versus 11P, stable and changing captions; verify 150 ms polling is active only as specified and duplicate mailbox reads do not submit new requests.
- Inject old-cue errors, empty/oversized results, A-B-A transitions, same-cue failures, invalid cue IDs, stale frames, changed preferences/key, pause and orientation changes. Check stale captions never display; only a validated superseded cue preserves approval.
- Test expiry and noncooperative worker, user stop, background, resumed authorization; no overlapping worker or new provider fallback. Test continuous playback over hours; no new total duration cap.
- Verify dynamic PiP and one-shot behavior unchanged; native availability error handling and feedback filtering on actual device.
