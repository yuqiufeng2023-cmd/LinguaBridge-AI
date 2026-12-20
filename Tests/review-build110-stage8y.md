# LinguaBridge AI v0.9.11 Build 110 — Stage 8Y

Base: exact Stage 8X review archive. No version, deployment target, permission, signing, decoder, provider or broadcast extension changes.

## External reference review
- AFM Screen Translator: https://github.com/Chedrian07/afm-screen-translator (MIT; project requires iOS 26+). Reviewed README, iOS limits and Sources/AFMScreenTranslatorKit/Overlay/PiPOverlayController.swift. Its design separates screen acquisition and host rendering; it uses native PiP state callbacks. Its FoundationModels dependency cannot replace our iOS 18-compatible path. No external code or dependency was copied or bundled. OCRTranslateApp repository access was incomplete; not imported.
- Apple AVKit delegate documentation: https://developer.apple.com/documentation/avkit/avpictureinpicturecontrollerdelegate/ ; stop completion is asynchronous: https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/stoppictureinpicture%28%29 .

## Changes
- Retain the closing model, controller and display layer for outstanding native start/active PiP even after page dismissal. Revoke captions/render generation and clean the diagnostic capture config before requesting native stop. Retain the shared audio/media owner until matching terminal callback. Late didStart requests stop again without rendering any more captions. Stale callbacks for other controller identities cannot finish retirement. A late failed-start callback is accepted only when still awaiting start failure and system does not report active. No guessed timeout releases native resources.
- Normal no-start or native terminal closure restores audio immediately subject to existing audio-configuration and ownership guards. Display warning while retiring. Prevent new preparation until retirement clears. System media reset observed during retirement discards saved configuration. This preserves current synthetic-only simultaneous capture policy and one-shot real-caption preview, without enabling real concurrent OCR/PiP.

## Validation
Stage 8Y: 16,000 combinations of actual portable retirement predicate and media gate (simulated native lifecycle, not native callback execution); Stage 8N startup and Stage 8X ownership regressions passed. 25 production Swift files parsed; six shell scripts syntax checked. Full historical runner updated, not rerun. No iOS SDK type-check, Xcode build, signing, device test, GitHub push or real API calls.

## Limits and next step
If system never supplies a matching terminal callback, the app conservatively retains one retiring owner/layer and blocks participating media jobs until process restart. Actual system callback ordering, suspended app behavior, audio restoration after dismiss/reset, memory use and capture shutdown still need iPhone validation. The app cannot guarantee removal of the last system-composited frame while suspended. No cross-process ownership or continuous cross-app translated captions implemented this stage. Next: capture extension cleanup and heartbeat/echo suppression design; review modern sample buffer renderer and host pipeline before enabling live OCR with PiP, then network checkpoint/recovery and cloud consent. No fixed total duration added.
