# LinguaBridge AI v0.9.11 Build 110 — Stage 9Q

Baseline: Stage 9P REVIEW ZIP, previous manifest verified before editing. No version, iOS deployment target, entitlement, provider default, dependency or native player change. All prior paths preserved.

## Reference design
Subtitle Edit's public video OCR documentation describes collapsing similar consecutive frames and merging repeated OCR results (https://github.com/SubtitleEdit/subtitleedit/blob/main/docs/features/video-ocr.md). Swift Async Algorithms documents exact consecutive duplicate removal (https://github.com/apple/swift-async-algorithms/blob/main/Sources/AsyncAlgorithms/AsyncAlgorithms.docc/Guides/RemoveDuplicates.md). Independently implemented a stricter timestamp-only decoded-frame rule; no fuzzy text merging, pixel similarity threshold, external code or dependency. Exact normalized subtitle matching and existing two-frame confirmation retained.

## Production modifications
- `PositionedTranslation.swift`: `RegionVideoFrameEvidence` retains only the last successful decoded frame PTS and monotonic sample time. Reject nonfinite, negative, backwards values; duplicate PTS cannot renew evidence or count toward stability. Gaps over two seconds in PTS or sample time break the cue; the next distinct frame starts a new sequence. The two-second evidence lease and existing 1.5-second media-clock freshness tolerance are not total playback or translation duration limits.
- `RegionLiveVideo.swift`: skip Vision OCR for repeated decoded PTS after a successful observation; still permit an already stable fresh cue to start after a prior worker drains. Check playback speed, media clock and sample age before accepting OCR; invalidate cue and preview on pause, missing/stale/invalid frame and discontinuity. Check fresh evidence before translation dispatch, each cloud part and final result. Stale results cannot repaint a valid new cue. Existing worker cancellation/drain and bounded exact cache remain; no new API or fallback. A freshness-revoked task does not itself stop an otherwise authorized session. Seek notification still requires manual restart as before.

## Verification
New portable tests: 1000 duplicate PTS observations, pause/freshness/time jumps/rollback, invalid clocks, exact Italian cue changes, stale reply exclusion, 20000 simulated sequence cycles and bounded cache. 6B, 6D, 9P targeted regressions passed. All production Swift parser checks and shell syntax checks passed. See log. No full historical regression run.

## Limits
Frame generator is still called; skip applies to OCR only, not video decoding. Sampling can miss an entire short subtitle or a pause/resume between observations. Slow or low-frame-rate playback can temporarily clear subtitles; no fuzzy matching or recognition confidence changes. Actual OCR/request savings, timing and pause behavior are unmeasured on device. No Xcode/iOS SDK type-check, signing, iPhone test, actual cloud requests or GitHub push. Cross-app capture and background translation behavior are unchanged. Next: review recoverable frame-generation/OCR failures and bounded recovery without retrying permission or provider errors.
