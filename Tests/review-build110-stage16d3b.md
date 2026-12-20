# Stage 16D-3B — bounded local capture during the next turn's handshake

Baseline: Stage16D3 archive; 735 prior manifest entries verified before editing. No native iOS build, real microphone, real vendor connection, or GitHub upload.

## Production changes
- After an explicit queued direction switch and a normal old-turn shutdown, the new generation can prepare its own existing audio engine/tap before the server-ready event. No concurrent microphones, no old-turn audio transfer, and no new service request beyond the existing next session. Initial starts and automatic reconnection remain handshake-first.
- New per-generation `LiveHandoffBudget`: at most 4 seconds of monotonic time and mono 16-bit PCM, 80 chunks, 128,000 bytes for Gemini 16 kHz or 192,000 bytes for OpenAI 24 kHz. The actual buffer may fill earlier. Existing AsyncStream backpressure remains. No audio consumer is created until the new server confirms readiness; same stream and engine are then used in FIFO order. Local buffer is memory-only, not a replay cache. Failed admission, timeout, cancellation, route loss, engine failure or media reset stops the new turn and discards unsubmitted pre-ready audio; no automatic replay. Ordinary connection timeout is unchanged; explicit handoff handshake is now limited to 4 seconds, so slower connections require manual restart. This is a conservative safety trade-off, not proven optimal on real devices.
- Chinese/Italian notice differentiates old-turn draining, connecting without capture and local next-turn recording. Existing confirmed captions and previous history handling retained. Native audio route/configuration handling now covers pre-ready capture too. Additional capture-loss checks before send loops.
- New direct production budget and extracted controller tests wired into first CI shard. No added third-party dependency.

## Local verification
- 215 new assertions passed (budget limits, invalid counts, cancellation, duplicate ready, FIFO with real AsyncStream, stale generation, single engine/owner, teardown; AVFAudio mocked, no vendor network).
- Stage16D1 112 assertions, Stage16D2 4,023 assertions, Stage16D3 handoff test passed. All 25 production Swift files parsed. 55 Python build-policy tests passed (16+9+10+20).
- Broader LockedControllerSmoke invocation timed out during the combined regression run; no pass/fail result obtained, must rerun before closure. Prior historical suite not exhaustively rerun.

## References
- https://developer.apple.com/documentation/swift/asyncstream
- https://developer.apple.com/documentation/swift/asyncstream/continuation/yieldresult
- https://developer.apple.com/documentation/avfaudio/avaudionode/installtap(onbus:buffersize:format:block:)

## Remaining / next
C-03 remains partial. No capture while old-turn ASR/text/audio drains, during permission checks, or while the audio engine is being restarted. True continuous handoff requires a separately reviewed capture ownership/format/consent architecture and device validation; do not mark as resolved. Native WebSocket readiness, 4s policy under slow networks, audio timing/quality, and actual microphone ownership remain unverified. Next Stage16D4: audio route and echo safety, which is also a prerequisite for safely overlapping local capture and playback. No formal Xcode compile or IPA.
