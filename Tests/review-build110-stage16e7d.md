# Build110 Stage16E-7D — experimental foreground continuous offline translation

Baseline: Stage16H2 complete review ZIP. Retain all previous changes and paths. No GitHub push, native build or provider request.

## Production changes
- Add producer-owned live cue snapshots using existing two-frame stability and bounded normalized source, same UUID across matching frames; stale, rejected or new text invalidates existing caption. Explicit continuous foreground Apple opt-in, separate from one-shot handoff, diagnostic default unchanged. At most one native call, latest-only (no queue), attempt at most once per producer cue, 10s call deadline independent of refreshed cue age. New cue arriving during prior call is only eligible after prior call returns. No retry or cloud fallback. Stable repeated subtitle is not repeatedly translated; unstable or too brief text may be missed. Source freshness four seconds; displayed result tied to fresh current cue, sampled by 250ms refresh, not an instantaneous hardware guarantee.
- Native call shares AppleTranslationCallGate, installedSource only, no language download request. Cancel/stop/selection change/background invalidates publication; release media lease only when stream stop, OCR drain and both translation tasks have returned. UI status distinguishes continuous experiment; privacySensitive result and overlay marker reduce self-capture feedback (not proof of real OCR feedback immunity). Current language pairs remain 12 Latin-source to Chinese variants. No pixel/audio recording or disk output added. No automatic provider switching. Existing one-shot and frame counting preserved.
- New test added to unified plan: 171 groups in same 8 shards. Two production Swift files modified; RegionCaptureView change is explanatory text only.

## Verified in this turn
- 2,416 continuous translation assertions compiled with Swift 5 strict concurrency complete and warnings-as-errors using production portable sources; 13 static source integration checks. 120 scenarios covering stable cue refresh, single attempt, invalidation, old completion, retained slot, wrong session, expired caption; malformed result and deadline checks.
- 3 previous suites passed: 3,600 lifecycle, 3,229 OCR, 3,615 one-shot handoff assertions (plus 44 source checks). 67 policy tests (22 dependency, 9 SDK, 16 runner, 20 bundle). 26 production Swift source syntax parses (updated files parsed again after final UI change). All are portable/static checks, not iOS execution.
- Native SDK command attempted, exit 127: xcrun missing. No claim of typechecked iOS branch or real frame metadata correctness. Full 171 groups not run this turn.

## References / design basis
- https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios — official example for native screen output/background mode. No new background entitlement/mode added here.
- https://developer.apple.com/documentation/translation/translationsession/init(installedsource:target:) — use installed languages without requesting downloads.
- Reuse in-project RegionFrameStability, RegionDynamicAppleText, AppleTranslationCallGate; no third-party dependency or external code vendored.

## Remaining / next
16E-7E: experimental cloud translation integration with explicit consent and frozen engine authorization; separate background/PiP work after verifying actual SDK. Current opt-in path stops when app backgrounds and is disabled by default; not a usable cross-app solution yet. ScreenCaptureKit frame metadata, native concurrency, language packs, caption latency and hardware memory must be checked on real iOS 27. No new feature removal. Stage16I final audit remains pending.
