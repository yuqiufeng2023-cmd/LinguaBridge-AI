# Build110 Stage16E-6 — bounded OCR admission and raster protection

Baseline: Stage16E5 archive, 786 SHA-256 entries verified before modification.

## Production changes
- `OCRWorkAdmission` reserves before dispatch to the existing serial worker, with two total tickets (one executing, at most one waiting). Native cancellation does not release a ticket early; worker releases only after the autorelease pool and request cleanup, before resuming the continuation. Excess requests are rejected rather than queued without bound. The existing thumbnail optional-result API may still report a generic image-read failure when busy.
- `ImageOCR.upright` now throws on failed/cancelled preparation, invalid geometry or excessive source geometry; no fallback to the original unbounded image. Three screenshot callers and ordinary OCR updated. Already upright opaque scale-one images within 1800 pixels can bypass an extra raster. Preserve white compositing for transparent images. Source dimensions up to 16384 per side and 64 Mi pixels are accepted; 48MP photos remain eligible. Direct positioned OCR accepts upright images up to 2048 pixels per side (existing video decode remains 1920). Extreme panoramas or oversized inputs are rejected rather than silently altered. The 50 MiB compressed thumbnail input cap and 1800 pixel thumbnail cap remain.
- Broadcast extension rejects frames above 16 Mi pixels, 8192 per side or known raw buffer size above 96 MiB before constructing CIImage; zero reported size is allowed with geometry checks. Preserve frame-only probe behavior, existing 1280 crop reduction, throttling, duplicate-frame policy, synchronous/no-backlog callback model. Drop OCR results older than four seconds before extraction/hashing. No time limit on continuous valid capture, no new network calls.

## Actual checks
- 6,897 portable assertions directly compile production admission and raster policies; 10 textual integration checks. 1,000 sequential ticket cycles, 100 concurrent drain cycles, boundary and invalid geometry cases. This is not a native Vision throughput benchmark.
- Stage12B 20,000 ordered extraction and 20,000 cancellation comparisons passed; integration checks passed.
- Stage16E1 broadcast mock handler 19 assertions passed including oversized frame rejection and subsequent normal frame recovery; 86,423 authorization policy assertions passed. Mock CVPixelBuffer data-size shim added.
- Stage16E5 1,093 scene policy assertions and 13 textual integration checks passed.
- 25 production Swift files parsed; SDK preflight 9, dependencies 16, release bundle 20 fixture tests passed. New smoke suite connected to existing CI workflow; CI itself not run.

## Remaining / tradeoffs
Bounds apply to admitted work and geometry, not total process RSS or Vision's private buffers. A hung native task still owns its ticket until exit; no unsafe parallel native restart. Source-image decoding, photo-picker Data allocation before validation, main actor behavior, OCR accuracy, actual peak memory/CPU/battery and real long-duration capture remain unverified. Device checks and Xcode SDK typechecking are still required. Frame rejection may temporarily clear captions on very large displays. Native ScreenCaptureKit migration remains open as Stage16E7. No extra third-party dependency, no removed function, no GitHub upload.

## References
- https://developer.apple.com/documentation/vision/recognizing-text-in-images
- https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/CoreImaging/ci_performance/ci_performance.html
