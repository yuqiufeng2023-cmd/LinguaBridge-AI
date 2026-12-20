# Stage 12C native acceptance (not executed)
- Xcode build both app and BroadcastOCR extension for iOS 18+; validate signing/entitlements and native PiP start.
- Exercise one-shot, foreground live and both Apple/cloud dynamic diagnostic modes. Use non-sensitive synthetic multi-page Chinese subtitles with mixed Italian/numbers/emoji. Compare original order and full text to 12B.
- Simulate memory warning while on page 2, before/after dwell boundary: unchanged valid cue should not reset page 1; newly selected cue must start page 1; expiry/blank/overlay invalidation must flush old caption even under backpressure. Check style changes, pause/resume, close and repeated warnings.
- Confirm anti-feedback marker and exact page digest, config revocation, expired lease, old result rejection and cloud admission limits unchanged; no unexpected API calls.
- Instruments: compare allocation count, CPU, peak RSS and energy to 12B with same text, size, mode, cadence and device; test 30/60 min runs. Native layer may retain frames after optional raster eviction; do not assume RAM savings from mock references.
