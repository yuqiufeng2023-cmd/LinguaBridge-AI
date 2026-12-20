# Device checklist — Stage 12B (not executed)
- Build both iOS targets with Xcode; run screenshot text OCR, positioned OCR and region video OCR; compare line order and text against 12A.
- Repeat start/stop, pause/resume, seek, background and memory warning with Vision in flight; verify no stale overlay or duplicate worker; cancelled task drains before restart.
- Test empty frames followed by new captions: two distinct frames still required; no blank-state flicker; compare pause/resume responsiveness.
- Profile sustained OCR with Instruments Allocations, VM Tracker and Energy Log; compare peak and steady memory against 12A. No measured improvement asserted.
- Verify both Apple and cloud paths, authorization, error and cancellation handling; confirm no increase in cloud calls after stop.
