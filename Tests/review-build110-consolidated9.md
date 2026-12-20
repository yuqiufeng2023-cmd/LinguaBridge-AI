# Consolidated 9 — Stream credential boundaries and model compatibility

Baseline: Consolidated 8, v0.9.11 Build 110. Scope U-06/U-23 and U-09/U-30. No new dependency or intentional feature deletion. Native verification remains open.

## Changes
- Streaming accumulator: retain the original independent full-result credential check, ASCII path and response-safety checks. Mixed-Unicode append scans the new delta plus an overlap bounded in graphemes by the decomposed credential scalar count plus one, rather than copying and scanning the entire accumulated translation on every append. This includes the mutable last grapheme. Ordinary delta work is bounded by delta and overlap size; pathological long graphemes can still be expensive. Not a claim of universally constant-time processing.
- Preview: preserve full-string credential detection and the original Character-level KMP protection, add canonically decomposed scalar suffix matching, withhold entire original graphemes covering a partial match, and handle possible reordering in the unfinished final cluster using the Character KMP failure chain. Preview can conservatively withhold more text than before until a later delta or final result. No persistent hold state required. Full preview inspection is still throttled and may scan all text; U-13 short-key policy is unchanged.
- Model IDs: normalize whitespace at the shared retired-alias migration entry and avoid treating whitespace alone as a retirement. Preserve existing DeepSeek migration and disabled-thinking policy. Normalize Gemini generation/positioned configuration decisions, including migrated aliases. No claim that all configured Gemini model IDs are live.
- Official OpenAI sampling policy: o1/o3/o4, base GPT-5, known pro/Codex variants and GPT-6 family use service sampling defaults. GPT-5.1/5.2/5.4/5.5 regular models support user-selected temperature with no reasoning; when custom sampling is requested and no effort is explicit, specify `none`, and surface this behavior in Settings. Explicit higher effort is preserved with incompatible sampling removed. Preserve chat aliases, ordinary models and custom gateways. Unknown versioned variants are handled conservatively. No automatic request retry or paid model fallback. Model-specific API contracts can change; not an exhaustive live-service capability database.
- Official OpenRouter model list: validate actual input/output modalities when provided, filter entries not accepting and producing text; preserve legacy rows with missing metadata, custom gateway behavior, malformed metadata handling and existing cumulative limits. Claude's documented capabilities object does not contain a universal text input/output marker; current Claude models are documented as text-output models. Do not invent such a field or replace existing Claude pagination/sampling checks. Dynamic capability coverage across every future provider/model remains open.

## Reference documentation
- https://developers.openai.com/api/docs/guides/reasoning
- https://developers.openai.com/api/docs/guides/latest-model?model=gpt-5.1
- https://developers.openai.com/api/docs/guides/latest-model?model=gpt-5.2
- https://developers.openai.com/api/docs/guides/latest-model?model=gpt-5.4
- https://developers.openai.com/api/docs/guides/latest-model?model=gpt-5.5
- https://developers.openai.com/api/docs/models/gpt-5.3-codex
- https://openrouter.ai/docs/api/api-reference/models/get-models
- https://platform.claude.com/docs/en/api/models/list
Existing KMP and provider policy mechanisms extended; no third-party source copied.

## Evidence (Linux)
- `run-consolidated-stream-model-smoke.sh`: 8,252 assertions passed, includes 1,200 seeded random stream sequences, full accumulated-text differential oracle plus JSON safety, explicit combining-mark and emoji splits, every scalar cut of known credentials, model sampling/normalization and URLProtocol model-list tests. Mixed stream (240,000 bytes in 2,000 events) approximately 0.026 seconds in this test environment; not a device performance guarantee or baseline comparison. Initial test failure was due to oracle omitting the independent JSON-field-name credential guard (e.g. key `a` in `delta`); corrected oracle includes both guards. Existing preview oracle now requires new output to be no less protective, with exact expectations retained for ASCII and explicit known Unicode splits.
- Eight historical groups passed: ConsolidatedPreview (3,530 assertions), ConsolidatedModelList (19), Stage16B (66), Stage16B3 (56), Stage13E, Stage16I4Fix12F (136), APISmoke, ConsolidatedAuthorization (77 + source guards).
- 85 engineering gates passed: 23 regression-runner, 22 build-dependencies, 31 release-bundle, 9 SDK preflight. The interrupted runner was rerun independently and passed. Swift frontend syntax parse of all production Swift files and BroadcastOCR passed. Unified plan 208 groups; full plan not run.

## Closure boundary
U-06/U-23/U-30 have targeted code changes and regression evidence. U-09 has targeted official OpenAI/OpenRouter policy fixes, but exhaustive cross-provider capabilities and actual provider requests remain open. Unicode tests demonstrate covered cases, not a proof over all Unicode; Darwin/Foundation, stream integration and actual performance still need native checks. No Xcode build, native XCTest, iPhone install, paid API call or complete 208-group regression performed here. U-01 signature/device gate and earlier outstanding tasks unchanged. No historical 135-item ledger closure asserted.
