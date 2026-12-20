# LinguaBridge AI v0.9.11 Build 110 — Stage 11H

Baseline: Stage 11G archive (429 files), manifest verified before editing. Original ZIP unchanged.

## References and scope
- Apple AVPlayerItemVideoOutput: https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput
- Apple hasNewPixelBuffer and copyPixelBuffer: https://developer.apple.com/documentation/avfoundation/avplayeritemvideooutput/hasnewpixelbuffer(foritemtime:)
- Public Swift port of Apple's AVBasicVideoOutput: https://github.com/ooper-shlab/AVBasicVideoOutput-Swift — separate output attached to the existing item; rotation needs explicit handling. No third-party source copied or dependency introduced.

## Changes
- Opt-in experimental native player frame source, off by default. Existing AVAssetImageGenerator route remains default and fallback. Same AVPlayer and audio playback. No suppression of player rendering. Only single-track, identity-transform, integer dimensions <=1920 each, matching encoded/clean aperture/presentation dimensions qualify. Rotated, unusual geometry, multi-track, larger videos or unknown metadata use compatibility route. Metadata probe adds work at file open even when experiment is off. No new file duration/format limit.
- Direct route checks new buffer availability, actual display timestamp (within 1 second of request), pixel format and exact geometry. CIContext reused on a serial queue, with no overlapping render/OCR. Missing buffers never count as a second observation or renew evidence. Three consecutive misses or one invalid result switch permanently to compatibility route for that scan; new playback epoch clears miss counter but does not re-enable a disabled route. Route switch revokes previous evidence and pending translation before compatibility OCR; existing freshness checks and strict revision gate still apply. The actual frame presentation time, not the requested time, drives evidence. Missing frame may retain previously fresh evidence only within original lease. No extra cloud requests are deliberately triggered by the route switch, but re-confirming a cue can generate a request under existing gate rules.
- Detach on fallback, stop, cancellation, memory warning, disappearance or scan exit; release renderer reference and keep in-flight native operation/scan ownership until it returns. Existing watchdog guards asynchronous render; synchronous AVFoundation output calls on main actor remain a native risk. Generator object is constructed as before but image(at:) is not called while direct route succeeds. Native output may itself require conversion/copy; actual decoder reuse, CPU, memory, thermal/latency benefit is unmeasured. No changes to PiP, cross-app capture, providers, subtitle appearance or audio translation.

## Verification
See build110-stage11h-test.log. Linux Swift smoke tests exercise portable eligibility, timestamp, miss budget, epoch and evidence models; prior regression scripts and syntax parsing do not type-check or execute Apple frameworks. No Xcode/iOS SDK compilation, live API, device validation, signing or GitHub upload. Default-off decision is deliberate until real device checks.
