# LinguaBridge AI v0.9.11 Build 110 — Stage 8Q

Base: Stage 8P review archive. No native build, upload or live API request.

## Changes
- Retain one bounded, fully played prior subtitle cue for automatic resume at exactly the same position and configuration (source/target, engine, credential digest, recognition mode, prompt and preferences). Invalidate on explicit seek, scope or position mismatch, file close, configuration invalidation, end-of-file restart and normal completion. Do not retain context across an empty or explicitly skipped window. The existing 3-second context gap and exact-text cache rules remain; this does not guarantee cache reuse if recognition segmentation changes.
- Preserve the prior completed window context when preparing the next window fails or a seek transition is interrupted. No automatic replay of failed cloud requests, no automatic skip of failed recognition, and no new service fallback.
- Make resume, transcript collection and subtitle display use the same bounded playback position. Correct up to 2 ms of rounding only when the native player item is ready and its actual CMTime reaches its configured end, rather than relying merely on a stopped player near the boundary. A manual pause 1 ms early is not completion. An OS/player reporting an end position short of that native boundary may now hit the existing stall watchdog; actual device validation is necessary.
- Normalize end-of-file restart to zero before creating the worker, so UI position and resume cursor agree even if setup fails. Keep explicit seeking while paused; no continuous scrubbing during playback and no new playback duration limit.

## Verification
Swift 6.2.1 Linux, Swift 5 source mode: Stage 8Q portable test plus Stage 7A–7D, 8O and 8P (six prior groups), including mock HTTP preference snapshot, 7,201 simulated windows spanning 24 hours plus 1 ms, exact context invalidation and native-completion boolean policy. 25 production Swift files parsed; shell syntax passed. See build110-stage8q-test.log. Not a complete suite rerun.

## Remaining validation
Native Apple SDK type checking, AVPlayer CMTime rounding/forwardPlaybackEndTime behavior, actual iPhone seek/pause/resume and ASR, Apple offline translation, live cloud billing/latency, memory profile, and cross-app PiP are not verified. Test very short final windows, final fractional milliseconds, slow networks and interruption recovery on a device. No Xcode build or GitHub upload.
