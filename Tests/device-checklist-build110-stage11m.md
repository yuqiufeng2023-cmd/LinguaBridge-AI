# Stage 11M device checklist (not run)

- Build with the supported iOS SDK and verify both targets, host and BroadcastOCR extension.
- Use non-sensitive Chinese, Italian and mixed-script text including emoji, numbers and combining marks. Compare actual preview with original authorized text; try each font and palette, narrow and large PiP sizes, and text requiring multiple pages. Check no clipping, stable black marker bands and no infinite cycling. Upstream truncation remains 120 characters.
- Pause just before a page change, resume, simulate layer backpressure, force a render error, change font/size and check that old pages cannot bypass current full-cue authorization. Actual presentation timing may differ from enqueue timing.
- Verify original 20-second lifetime, immediate foreground/capture restart revocation, dismissal/low memory and audio gate behavior; no expired page may be enqueued. Do not extend lifetime to complete pages.
- Run both dynamic and live capture experiments with non-sensitive text; confirm whole-cue rendering and feedback guards remain unchanged, stop immediately if feedback loops appear. Check actual battery/CPU before claiming efficiency improvement.
