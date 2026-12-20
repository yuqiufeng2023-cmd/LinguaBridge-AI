# LinguaBridge AI v0.9.11 Build 110 — Stage 11B

Baseline: recovered exact Stage 11A archive from Library, verified every entry in its SHA-256 manifest. Stage 10L also recovered but not used to overwrite 11A.

## Reference research
- Apple AVPlayer timeControlStatus: https://developer.apple.com/documentation/avfoundation/avplayer/timecontrolstatus-swift.property — actual playback vs waiting; KVO support.
- Public OpenImmersiveLib player controller: https://github.com/acuteimmersive/openimmersivelib/blob/main/Sources/Controllers/VideoPlayer.swift — consulted search excerpt showing playback/buffering observation, no code copied.
- AVPlayerItemVideoOutput docs and public AVBasicVideoOutput Swift sample: https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput and https://github.com/ooper-shlab/AVBasicVideoOutput-Swift — reviewed as a future live-frame alternative, not adopted in this release. Existing generator preserves orientation and bounded decoded size; a video-output migration requires actual iOS tests.

## Changes
- PositionedTranslation.swift: a thread-safe playback epoch tracks observed playing/nonplaying state. Repeated playing notifications preserve the token; nonplaying revokes it; resumed playback gets a fresh UUID. No images, subtitles or credentials stored in this helper.
- RegionLiveVideo.swift: one KVO observer per scan, invalidated on scan drain; callback touches the lock-protected epoch only. Check actual timeControlStatus, forward rate, and epoch before decoding, before OCR and before accepting OCR. Associate accepted evidence with its epoch; cloud admission and final translation checks already call hasFreshFrame, now with epoch checks. On a changed epoch clear evidence, revoke prior source revision, request cancellation and interrupt local recovery evidence. Two new distinct frames required before new request or cached caption. Already submitted remote requests cannot be recalled; cancellation is cooperative. Watchdog retains the existing 250 ms polling and native job timeout; UI clearing is not guaranteed instantaneous. Only whitelisted transient local errors in interrupted playback skip recovery budget; permanent errors and deadlines remain terminal. No native worker ownership released early.
- No changes to native media engine, file picker, configured languages, Apple pack checks, duration limits, PiP, API configuration, signing or dependencies. Foreground-only OCR, not cross-app capture. Seek still stops scan and requires explicit restart.

## Validation and limitations
Stage 11B test executes actual portable epoch, evidence and strict subtitle gate; 20,000 pause/resume sequences plus 20,000 concurrent accesses; Stage 9Q/9R/9S and 11A regressions; production Swift parse and shell syntax. This is not a real KVO event test, native scheduling/latency test or a complete historical regression. KVO notification delivery and AVPlayer state integration require Xcode type checking and device testing; there can be a short stale display until the main actor processes invalidation. No iOS SDK/Xcode build, signing, iPhone, actual Apple or cloud API call, or GitHub push. No measured memory/energy savings.

Next: Stage 11C Apple offline engine and language pack handling audit; preserve separation of region OCR, audio translation and video speech translation.
