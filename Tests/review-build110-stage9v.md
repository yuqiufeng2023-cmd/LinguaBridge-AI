# LinguaBridge AI v0.9.11 Build 110 — Stage 9V

Baseline: exact Stage 9U REVIEW archive; SHA-256 manifest checked before edits. No version, deployment target, entitlement, signing, decoder, or provider changes.

## Reference design
- https://github.com/mik3yyy/screen-translator — user-initiated ReplayKit broadcast, Vision and system PiP.
- https://github.com/Chedrian07/afm-screen-translator — extension/host separation and avoidance of self-captured overlay feedback.
- https://github.com/limaoswag-wq/OCRTranslateApp — documented Vision/Apple Translation/PiP architecture, a possible next-stage investigation.
Read public documentation; independently implemented the code. No third-party code or library imported.

## Changes
- Explicit fixed-phrase diagnostic mode separate from frame-only and OCR-completion-only modes. Fixed Italian recognition language, selected crop and orientation. Closed enum of three known public Italian test phrases; two separate consistent frames required via existing time/PTS stability policy. Exact normalized whole string, no fuzzy matching. Reject marker, nonmatching/mixed/overlength text, missing candidates or >40 observations. Reset on pause, resume, stop, failed capture, unrecognized content and invalid sample order. Chinese output never matches the Italian fixture whitelist; no arbitrary OCR text crosses process boundary in this mode.
- Latest-value mailbox publishes only the enum (plus existing state/timestamps) after successful OCR. Strict mode/segment/state validation; invalid payloads do not overwrite valid mailbox. Ordinary capture cannot authorize from diagnostic mode. Old extension without fixture support may publish completion status but cannot demonstrate fixture matching.
- PiP maps the enum to fixed Chinese captions, flushes on a changed diagnostic status before renderer backpressure/playback checks, and revalidates status after drawing and before enqueue. This is not a real translation request, nor proof that every intermediate frame is observed. A→B→A between polls may remain invisible; host suspension can leave last frame displayed until scheduled. Current freshness window remains 4 s; existing first-callback 120 s and 12 s renewal lease unchanged. No fixed video length limit.
- Explicit UI entry describes the fixture and lists three test phrases. No cloud requests, Apple Translation calls, new background modes, fake audio keepalive or arbitrary OCR text persistence in the fixture. The three known enum values are written locally until replaced/cleaned, so even these are not claimed to be secret. Existing ordinary foreground translation path unchanged.

## Verification
New 9V portable production-policy/local filesystem test: 20,000 simulated transitions, duplicate frames, feedback/nonmatch rejection, mode and payload isolation, blank/stale/expired cue clearing. 9U, 8E, 9B and 6C targeted regressions passed. All 25 production Swift files parsed; shell syntax passed. No native SDK typecheck, Xcode build, signing, iPhone test, actual Vision or API request, GitHub push, or full historic suite rerun.

## Device test and next milestone
1. On a signed device use a non-sensitive test note in another app, calibrated region, containing only one of the listed Italian phrases (no other text in crop). Prepare PiP, start it, explicitly authorize system broadcast. Display each phrase, switch, remove, pause, rotate, cover with overlay; check Chinese fixed caption and clearing. Confirm the elapsed counter continues outside host, and inspect thermal/memory and stop/cleanup. Do not equate fixture recognition with translation engine accuracy or availability.
2. If coexistence works on supported OS versions, investigate real Apple Translation session ownership and explicit source-text authorization. If host suspension prevents reliable execution, do not claim a true cross-app continuous translator. Preserve no-silent-cloud-fallback requirement. System stop may require Control Center.
