# Build 110 Stage 11K source review

Baseline: full Stage 11J archive. All 446 SHA-256 manifest entries verified before modification; existing 447 files retained. Production edits confined to RegionCaptureChannel.swift and RegionPiPPreview.swift.

## Implementation
- Preserve the 640×360 video raster, two existing anti-feedback markers, fixed sample cadence, playback/retirement lifecycle, and cue identity checks. Reserve body rectangle between markers; measure NSString multi-line layout with usesLineFragmentOrigin and usesFontLeading and draw using the same options and attributes. Center vertically, ceil measured sizes, allow four pixels of height margin, clip to body as defense-in-depth.
- Standard maximum 44 pt; compact render-size hint maximum 56 pt; minimum 20 pt on the internal 640×360 raster. Try word wrapping first and then character wrapping, at most 38 measurements for valid hints. Reject invalid size callbacks and inputs exceeding 4096 UTF-8 bytes. For text that cannot fit at the minimum readable size, draw a Chinese overflow notice or markers alone if even that notice fails. Do not silently crop an arbitrarily long translation; existing upstream 120-character one-shot/dynamic caption limit is unchanged. The internal raster font is not the final physical display font.
- System render-size callbacks only invalidate pixels when the hint changes between two tiers. Retain the selected cue and text, do not restart playback, do not create an immediate render task, and do not flush solely because the font changed. Next normal tick rechecks permissions before enqueue. Old/retiring controller callbacks are ignored. Fixed aspect ratio avoids renegotiating video buffers; does not provide free aspect-ratio control.
- Overflow notices do not publish or renew a dynamic feedback digest for the undisplayed translation. Full captions still require the same final authorization and digest publication; earlier digest expires via existing policy. Existing marker/feedback protection remains best effort; wrapped text may OCR differently. No changes to the translation engines, network requests, background permissions, or playback duration policy.

## Public references (independent implementation)
- https://developer.apple.com/documentation/foundation/nsstring/boundingrect%28with%3Aoptions%3Aattributes%3Acontext%3A%29
- https://developer.apple.com/documentation/uikit/nsstringdrawingoptions/useslinefragmentorigin
- https://github.com/autresphere/ASBPlayerSubtitling (public description of native subtitle integration; no code imported)

## Verification limits
Portable Swift smoke tests use injected geometry predicates, not UIKit font shaping or actual PiP. Test render-size bounds, font search, overflow, Unicode byte limits and cache invalidation retaining cue identity. Existing Stage 11J, 11A, 9O, 9W, 9Z portable regressions rerun. Production Swift syntax parsed on Linux, not typechecked against iOS SDK. No formal Xcode compile, real provider requests, native translation, device tests or GitHub upload. Validate actual boundingRect/draw clipping, glyph metrics, render callback units and frequency, rotation, marker OCR and feedback suppression on device before release. System controls can still obscure text; no promise of continuous cross-app background execution, complete rendering of arbitrarily long text, or measurable power improvement.
