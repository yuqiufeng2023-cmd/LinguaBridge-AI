# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4 Fix 12F

Baseline: Fix 12E. Verified all 1,794 baseline hash entries before modification. Original 135-item audit tracker preserved byte-for-byte. This is a targeted follow-up, not a complete closure of that tracker.

## Reproduced defects and fixes
- `API.swift`: a malformed Claude text_delta (numeric text) was silently ignored and a subsequent normal terminal event returned the remaining partial translation as successful. Explicitly malformed recognized text events now throw rather than disappearing. Validate recognized OpenAI Responses deltas, Chat choices/deltas/finish markers, Claude blocks/deltas/stop markers, and Gemini candidates/content/parts/finish markers; reject invalid candidate indexes (including JSON booleans). Keep omitted single-candidate indexes, null Chat finish_reason, usage-only chunks, and legitimate nonterminal Gemini finish enums. Claude content after a normal stop is rejected. This is structural validation, not a guarantee of semantic translation completeness or all provider event-order invariants.
- `API.swift`: Claude input_tokens excludes cache reads and creation; baseline returned 50 rather than 170 for 50 uncached + 100 read + 20 creation. Sum these only for Claude, checking each value and the existing token limit. Malformed or excessive cache counts make input unknown. Missing/null optional cache fields do not add tokens. OpenAI and Gemini prompt totals already include cache hits; do not add them a second time. Preserve prior cumulative stream-usage merge, existing receipt schema and storage.
- `API.swift` and `ScreenshotTools.swift`: individually finite estimates can overflow in aggregate, and compactMap previously discarded complete receipts with unrepresentable cost. Use a guarded aggregate calculation; reject unrepresentable results, skip genuinely incomplete receipts as before. UI explicitly describes a flat-rate estimate, not actual billing, and discloses cache-rate differences. Historic receipts are not rewritten (cache breakdown was not retained).
- Add focused strict-concurrency smoke script to existing CI final shard, without changing build number, removing features or adding dependencies.

## Reference
Claude prompt caching, token breakdown: https://platform.claude.com/docs/en/build-with-claude/prompt-caching

## Executed verification
- BaselineProbe.swift reproduced malformed text delta, undercount and aggregate overflow on unchanged production API; log retained.
- Fix12F focused: 136 assertions, exit 0; Swift 5 mode, strict concurrency complete, warnings as errors; normal Claude usage snapshots, OpenAI/Gemini no double-count, malformed event checks across four modes, finite cost bounds, optional fields and valid streams.
- Stream transport smoke: exit 0, four real production SSE paths with test-only URLSession byte adapter/HTTP fixtures (not native transport).
- Stage16B3: exit 0, 56 assertions incl. 20,000 small deltas.
- Stage16I3: exit 0, 69 independent backup/usage assertions, 4 source wiring checks.
- UsageSmoke: exit 0, usage parsing, storage, concurrent writes, corrupt-file protection and retention.
- 26 production Swift files parsed successfully; syntax only, not Xcode type checking. Original audit tracker byte-identical.

## Limits and remaining validation
- No real API calls or charges. No change to HTTP retries or automatic replay. Some malformed provider/gateway streams that were tolerated previously now fail explicitly. Recognized event structure checks cannot prove a provider translated every word, and historical non-streaming compatibility fallbacks remain unchanged.
- Existing usage accounting counts recorded ordinary HTTP successes and confirmed SSE successes; failures, interrupted streams, actual cache-tier pricing, realtime audio and provider billing remain outside the scope of this estimate. Historical undercounted receipts cannot be reconstructed.
- Full post-fix 176-group regression, complete audit closure, native Xcode compilation, iOS URLSession and true provider tests, IPA and GitHub upload remain pending.
