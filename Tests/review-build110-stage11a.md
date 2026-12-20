# LinguaBridge AI v0.9.11 Build 110 — Stage 11A

Baseline: exact Stage 10L full archive extracted and verified against its SHA-256 manifest. The two production changes are restricted to dynamic PiP rendering and its portable cache; no project settings, engine, API admission, OCR sampling, playback duration, permissions or third-party dependency changes.

## Reference research
- UIPiPDemo (https://github.com/uakihir0/UIPiPDemo) demonstrates the public AVPictureInPictureController.ContentSource and AVSampleBufferDisplayLayer callback architecture. Consulted the public project description, not copied implementation.
- Apple AVSampleBufferDisplayLayer documentation: https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer/isreadyformoremediadata and https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer/flushandremoveimage%28%29. Preserve backpressure and image removal at revocation. Independently extend the existing project architecture.

## Production delta
- RegionCaptureChannel.swift: RegionDynamicRasterCache retains at most one immutable raster (or one non-sensitive waiting placeholder), keyed by full caption identity (run, cue ID, source, target), not by translated text alone. Changing identity or displayed text releases the cache reference. Explicit clear releases both identity and raster. A failed allocation is not cached; a later refresh can retry. No timestamped sample or authorization is cached.
- RegionPiPPreview.swift: use the raster cache only for dynamic Apple/authorized cloud PiP. Every 500ms tick still rechecks the driver and capture authorization, validates layer readiness, creates a fresh timestamped sample, and rechecks cue identity and feedback authorization before enqueue. On changed cue, failed render authorization, pause or close, remove old image and clear the relevant cache. Cue change, interruption, native termination and low-memory close preserve the existing ownership/cancellation guards. The existing native layer may retain a submitted buffer until it consumes or flushes it; this is a bound on the app's cache, not the native queue. No change to the feedback lease cadence or provider throttling.
- Waiting placeholder remains available for preparing PiP; no extra AI call or image/translation retention on disk. Existing single native job ownership, cloud consent and offline pack checks remain unchanged.

## Verification
See `build110-stage11a-test.log`. Actual Swift cache helper: 20,000 stable refreshes, one allocation; same translated text under different cue identity, same cue with corrected text, nil placeholder, failed allocation recovery, pause/clear and ARC weak-reference release. Targeted 9O, 9W, 9X, 9Z portable regression tests and extracted Apple bridge (mocked) passed. All production Swift files parsed and shell scripts checked. Full historical regression, actual UIKit pixel buffer renderer, iOS SDK type-check, Xcode build, signing, iPhone, actual Apple or cloud calls not tested. No GitHub push. Reduced raster construction count is a simulation result, not a measured improvement in battery, memory or actual latency.

## Next: Stage 11B
Concentrate on device validation prerequisites, foreground video OCR and Apple offline integration, rather than adding more linguistic heuristics. See `device-checklist-build110-stage11a.md`. Keep cross-app functionality explicitly experimental: iOS may suspend the app or disallow PiP plus broadcast; neither public sample nor portable tests establish background support. No private APIs or artificial audio keepalive.
