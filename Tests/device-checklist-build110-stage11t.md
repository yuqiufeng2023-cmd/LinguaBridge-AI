# Stage 11T device checklist (not yet executed)
- Test signed app and ReplayKit extension on iOS 18 and 27, fast and accurate OCR, both Chinese targets, foreground and experimental dynamic PiP.
- Instrument duplicate PTS followed by a distinct frame near the cadence boundary; confirm no duplicate mailbox timestamp, no duplicate stability credit, and no new-frame suppression beyond minimum cadence/cooldown.
- Pause/resume, stop/re-arm, revoke config during repeated PTS, invalid/backwards PTS and no callbacks; verify no stale caption or new provider request after revocation.
- Measure actual OCR rate, time to first new translation, shared container reads, CPU, peak extension RSS, thermal and battery under 30/60-minute playback; compare Stage 11S under same conditions. No expected numeric improvement asserted.
- Repeated cached captions plus more than 128 distinct cues: check cache reuse/eviction and no unexpected cross-session reuse.
