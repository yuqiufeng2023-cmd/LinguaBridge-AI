# LinguaBridge AI v0.9.11 Build 110 — Stage 11D

Baseline: exact Stage 11C archive, all 404 SHA-256 manifest entries verified before editing; original archive untouched.

## Reference research
- PeterPanSwift/VideoSubtitle public README (https://github.com/PeterPanSwift/VideoSubtitle): local AVPlayer, synchronized inline subtitles, visibility control, and cue identity. This project loads SRT and targets a newer SDK; only the design was referenced, not code or dependency.
- Apple AVPlayerItemVideoOutput (https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput) and hasNewPixelBuffer (https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput/hasnewpixelbuffer(foritemtime:)): considered direct decoded frame output; deferred because orientation, native rendering and device behavior need validation. Existing bounded AVAssetImageGenerator path preserved.
- Apple TranslationSession and LanguageAvailability (https://developer.apple.com/documentation/translation/translationsession and https://developer.apple.com/documentation/translation/languageavailability/status): preserve installed-pack checks from 11C and existing provider choice; no new native calls.

## Production delta
- RegionLiveVideo.swift: optional inline video subtitle overlay, enabled by default, top/bottom placement, original/translation/bilingual selection. Overlay does not intercept touches and is hidden from accessibility to avoid duplicate reading. Existing outside-player full text remains available (including when overlay is disabled); each inline language is capped at two visible lines with truncation. Bottom margin of 52 points is a provisional UI choice, not a guarantee of native control avoidance. Controls are session-local and not persisted.
- PositionedTranslation.swift: a read-only caption snapshot feeds both surfaces. Require two stable observations before showing original or cached/translated cue. Require authorized current playback evidence, epoch, current foreground lifecycle, active scan, resolved engine and preference snapshot at rendering. The existing 250 ms watchdog clears invalid frame evidence; no new polling, OCR, API requests, retained images or cache. Display changes cannot mutate the request gate or trigger translation. Old responses remain rejected by strict revision.
- No change to native decoder, speech/video audio path, Apple language pack handling, signing, iOS deployment target or cloud provider. No added total playback duration limit. Existing seek policy stops OCR and requires explicit restart; pause/buffer invalidates subtitle and requires new evidence after resume.

## Verification
See build110-stage11d-test.log for actual portable results. Tests compile production policy and API sources under Linux, not native SwiftUI/AVKit. Full historical regression not rerun. No iOS SDK type-check, Xcode build, signing, device run, live OCR, real Apple/cloud API, or GitHub push.

## Limits and next step
This is an inline foreground overlay within the existing page, not system fullscreen, picture-in-picture or cross-app overlay. SwiftUI scheduling, layout, native transport interaction, playback sampling, real translation latency and resource usage require device tests. Freshness is checked at render and in the existing scan/watchdog; actual display clearing may be delayed by UI scheduling. Native fullscreen may not show the overlay. Very short cues may be missed due to two-frame confirmation; translation may arrive after cue expiration. No empirical energy or latency improvement claimed. Next: native fullscreen/custom playback controls and seek/resume lifecycle design, then device validation of Apple and cloud paths before changing the decoder.
