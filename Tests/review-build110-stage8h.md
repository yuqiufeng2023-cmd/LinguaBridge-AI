# Build 110 Stage 8H — feedback suppression and native display hygiene

Based on Stage 8G. Production changes confined to PositionedTranslation.swift and RegionPiPPreview.swift. Preserve original build number, provider configuration, ordinary capture/one-shot PiP mutual exclusion, and synthetic-only coexistence. No changes to playback, speech, translation engines, permissions or dependencies.

## Implementation
- Share one display truncation function between foreground consumer and one-shot PiP. The relay remembers up to eight distinct accepted outputs (most recent first), bounded by the existing 4096-byte normalized output limit. Exact normalized full, truncated, truncated without ellipsis and three-dot variants are rejected. Clearing a frame does not forget these outputs; explicit session reset does. Delayed updates with a different session/generation cannot replace a live relay. The owner must explicitly reset before a new identity.
- Native PiP repeats the same OCR guard marker at the bottom of the surface as well as at the top. On display-layer failure, flush and remove the last image instead of only flushing pending buffers. The pre-prepare handoff remains unchanged so users can stop the system broadcast before preparing PiP.
- This is best-effort suppression, not a proof of feedback safety: a crop may miss both markers, OCR can misread arbitrary fragments, and legitimate source text equal to a recent output can be suppressed until eviction/reset. No concurrent real OCR/PiP or real background translation is enabled. No screenshot pixels or additional network traffic are retained or sent by these changes.

## Validation
25 production Swift syntax checks and five property-list checks passed on initial Stage 8H; the two modified Swift files were parsed again after final hardening. Portable regression stages 6B, 6D, 6E, 6F, 8A, 8C, 8D, 8F, 8G, 8H passed. Final source reran 6F, 8C, 8D, 8F, 8G and 8H successfully, including 86,400 simulated updates and stale identity rejection. The batch execution encountered tool time limits; individual checks completed, but the entire all-feature suite was not rerun in this stage. See log for exact output. No Apple SDK type-check, Xcode build, signing, iPhone, actual OCR marker visibility, audio session or provider verification. No GitHub upload.

## Next
Native device validation remains a gate for real concurrent capture/PiP. Further work can add a bounded, independently revocable native-renderer authorization contract and test synthetic lifecycle cases without enabling real background processing.
