# Build 110 Stage 8I — native one-shot caption authorization and interruption cleanup

Based on Stage 8H. Production changes confined to PositionedTranslation.swift and RegionPiPPreview.swift. No changes to translation engines, audio/video processing, ordinary speech, ReplayKit extension, build version or entitlements.

## Implementation
- Separate pending / authorized / revoked state machine owns the one-shot handoff. Pending may wait for system capture to stop but cannot display text. Explicit prepare after successful audio setup authorizes only the original 20-second lifetime. No renewal or reauthorization after revocation. Invalid time, rollback, foreground loss, expiry or capture restarting after authorization revokes permanently.
- Native start, tick, frame production and system did-start callback revalidate actual capture state and foreground state. Pending expiry is checked even before preparation; capture-stop prerequisites and synthetic probe gates are preserved.
- Native renderer closes on audio interruption beginning and media-services reset, with no automatic resume. Real caption preview closes on app resignation of active state. Notifications are delivered on the main run loop. Cleanup is idempotent, revokes/removes renderer-owned caption and closures, flushes display layer, and stops controller. Media-services reset discards unreliable prior audio state rather than restoring it. The parent sheet may still hold the original immutable handoff until dismissal; no claim of secure memory erasure.

## Verification
New portable test passed with 10,000 repeated revoke cycles; original lifetime, pre-authorization access, capture and foreground revocation, invalid and backwards time, and no restart verified. Six adjacent regression binaries (6F, 8C, 8D, 8F, 8G, 8H) emitted PASS and were individually rerun with exit code zero; initial parallel shell wrapper returned nonzero despite all six PASS messages. All 25 production Swift files parsed; five plist/entitlement/privacy files parsed; smoke shell syntax passed. No entire-suite rerun, Apple SDK type-check, Xcode build, signing, iPhone, system notification, PiP compositor, actual audio interruption or provider test. No GitHub upload.

## Device gate / next
Validate one-shot prepare, delayed system start after expiry, returning from background, interruption/reset and no accidental audio-session interference, and synthetic diagnostic isolation on iPhone. The OS may suspend callbacks or retain last composited image, so prompt visual removal is not guaranteed. Do not enable actual simultaneous OCR and native PiP without device evidence. Next source-only step: strengthen event-driven capture/configuration invalidation and test the integration boundary without enabling real concurrent processing.
