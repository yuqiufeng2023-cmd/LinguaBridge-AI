# LinguaBridge AI v0.9.11 Build 110 — Stage 11C

Baseline: exact Stage 11B archive from Library, all 400 manifest entries verified. Stage 10L and 11B both recovered; no rollback to 10L.

## Reference research
Apple prepareTranslation: https://developer.apple.com/documentation/translation/translationsession/preparetranslation() — may return while a pack is downloading; available iOS 18+. Apple LanguageAvailability status: https://developer.apple.com/documentation/translation/languageavailability/status — installed vs supported. Apple isReady: https://developer.apple.com/documentation/translation/translationsession/isready — iOS 26+ and can prompt for downloads in a UI-backed session; not adopted for this iOS 18-compatible change. Public SwiftUITranslation sample https://github.com/dougholland/SwiftUITranslation demonstrates TranslationSession/configuration and device-testing requirements; reviewed README, no external code copied.

## Production delta
- OfflineTranslation.swift: explicit preparation now shares the existing two native call slots with translation (including the direct PiP Apple path). Cancelling/dismissing does not release a slot until the underlying preparation call exits. No fixed install-duration limit added. Existing translation deadlines and empty output rejection remain.
- After preparation returns, request an independent system availability probe (never join an older probe), and report ready only if installed. Supported but unconfirmed, unsupported, unknown, timeout and saturation produce explicit messages rather than a false success. No original text in preparation job.
- Before UI-backed native translation, recheck pack status independently; reject unavailable/unknown and revalidate cancellation/current job. No implicit preparation call or cloud fallback is added. A pack may still disappear between the check and native translate, so native errors remain possible; this is not an atomic guarantee against system prompts. Direct installed-source PiP implementation unchanged.
- Extra system status probe per UI-backed request can add latency and hit the existing two-probe limit; no measured latency or energy improvement. The gate can remain occupied if a native call never returns. No new API provider, permission, playback engine or iOS target changes.

## Verification
Targeted actual production extracted helper/worker tests with mock UI and Apple session: six non-installed postconditions; preparation/translation shared capacity and 2,000 rejected preparations after cancelled native call; independent same-pair probe isolation, existing 9F/9M/8S bridge regressions. All production Swift parser and shell syntax checks passed. Full historical regression not rerun. No iOS SDK type-check, official Xcode build, signing, iPhone, Apple pack download, real API test or GitHub push. See test log.

## Next
Stage 11D: audit long-running region/video OCR and native subtitle session integration; keep video image OCR, video speech subtitles and audio translation distinct. Cross-app PiP remains experimental and requires native testing; no promise of continuous background execution.
