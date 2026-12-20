# Stage 11S device checklist (not executed)
- Keep one stable caption; delay provider past 15 s. Verify no late text, stop and explicit restart required.
- Change cue A to B while A is pending; return A at 15–19 s. Verify A never renders/caches, no duplicate concurrent task, B (or newest stable cue) resumes without reauthorization within same run.
- Force cancellation-ignoring provider beyond 20 s; verify stopped state and retained worker gate, no overlap even after restart attempt.
- Test A-B-A with distinct IDs, blank OCR, wrong orientation, marker/feedback, stale mailbox, pause/resume, background, engine/key/preferences changes: no unauthorized recovery or stale render.
- Test Apple installed-pack and consented cloud modes, including multipart authorization. Verify requests sent before cancellation may be billed, no fallback or same-request retry.
- Measure actual latency, battery and memory during extended playback; verify dynamic PiP 240/120 character behavior unchanged.
