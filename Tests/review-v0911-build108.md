# LinguaBridge AI v0.9.11 Build 108 — targeted follow-up

Based on the uploaded Build107(1).zip (90 files), with no GitHub upload or native build.

## Changes
- Streaming HTTP 429: apply the same bounded JSON error-envelope parser as the non-streaming route even if a proxy mislabels or omits Content-Type. Preserve 64 KiB + one overflow sentinel, cancellation, explicit rate_limit_exceeded requirement, quota/ambiguous pause, 0–1s Retry-After policy, and no partial-SSE replay. Successful SSE responses still require SSE MIME. The byte limit does not itself impose a time limit; existing network/worker timeouts remain.
- Final ASR text classified as a possible wrong-language segment is retained (trimmed original final, not language-normalized) after existing credential checks, with localized review marker and unchanged segment numbering. It is not automatically translated or used as translation context. Temporary mismatched previews remain hidden. Failed/unconfirmed/weak-audio behavior and memory limits remain unchanged.
- Build number 108; README version history updated. Keep 400ms idle pre-roll plus triggering frame, 40ms manual-stop rescue, 60ms gate, automatic retry delays, and reconnect policy unchanged. No manual per-sentence retry feature yet; no claim of improved native Italian ASR accuracy.

## Local verification
- Swift 6.2.1 Linux, Swift 5 source mode: all 17 production files syntax parsed.
- Fail-fast smoke script completed groups 1–6, then reached the execution time limit at group 7. Groups 7–10 independently completed with exit 0: locked controller, ordinary speech controller, feature103, streaming transport. Thus all ten groups passed across runs, not a single uninterrupted run.
- Portable XCTest: 8 tests, zero failures.
- New stream fixtures cover text/plain, application/problem+json, missing MIME, HTML error and text/plain quota on both routes, plus existing 429 fixtures (20 paths total).
- New controller tests assert both script mismatch and a mocked language-recognizer mismatch preserve raw text, never submit rejected text, continue translating later valid segments and preserve clear-screen behavior.
- Native Apple NaturalLanguage recognizer, URLSession.AsyncBytes, WebRTC VAD, actual audio/latency/charges, Xcode typecheck/build/signing and installation remain unverified. Test iPhone Italian-to-Chinese and Chinese-to-Italian speech, names, short utterances, noisy conditions, network loss and history before release.
