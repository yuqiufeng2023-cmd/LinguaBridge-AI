# Build110 Stage16B-3 — bounded transport and accumulator

Baseline: Stage16B2 review ZIP. No production iOS build, signing, or real vendor calls.

## Production changes
- `TranslationAPI`: separate ephemeral/no-redirect/no-cookie native session for Locked spoken translation, 30s per-request and resource timeout; LiveController calls `forSpokenSegment()`. Existing 35s controller deadline and cancellation/draining semantics remain. Injected fixture session preserved; both production sessions record usage. Standard resource remains 180s; cloud model GET remains 45s; <=16KiB encoded cloud POST uses 90s inactivity timeout, larger and local requests retain 180s. A request inactivity timeout is not a total deadline. No automatic replay added.
- `TranslationStreamAccumulator`: incremental UTF-8 count, ASCII-only bounded overlap credential search (full Unicode fallback), final Responses replacement guard. Preview still performs full secret check; only suffix length calculation reduced. This is not a full streaming transport redesign. Existing 512,000-byte output and SSE limits remain.
- Gemini: official known Gemini 4 Hydrogen/Neon/Carbon families receive positioned JSON array schema with required integer id and string translation; unknown models/custom endpoints retain MIME only. No fallback paid request. Both parsers accept thought metadata without displaying it, but reject known tool/media fields even when marked thought. Existing caller-side positioned validation unchanged.
- CI/local smoke add direct API.swift tests. Audit tracker updated. No other production Swift changes.

## Verification
- Stage16B3: 56 assertions including 20,000 small ASCII deltas, split credentials including Unicode, cumulative output limit, session config and schema composition. Not a benchmark or native Apple transport test.
- Six previous suites passed: Stage16B1 (66), Stage16B2 (51), APISmoke, Stage14D (12 valid/23 invalid), StreamTransportSmoke (test-only byte adapter), LockedControllerSmoke (platform substitutes). Stage14D rerun after final schema change. 55 Python build-policy tests passed; all 25 production Swift files parsed. Direct API typecheck through Swift test compilation.

## Sources
- https://developer.apple.com/documentation/foundation/urlsessionconfiguration/timeoutintervalforrequest
- https://developer.apple.com/documentation/foundation/urlsessionconfiguration/timeoutintervalforresource
- https://aistudio.google.com/api-reference/generate-content/generate-content
- https://aistudio.google.com/docs/structured-output

## Remaining
- Real vendor schema acceptance, native resource timeouts, streaming transport/Unicode performance, UI/caption scans, Google key validation, broader model capability filters, realtime protocol and controller behavior not yet proven. Avoid changing DeepSeek low-latency policy or old protocol based only on audit recommendations. Further real-time issues are Stage16D. Proceed to Stage16C data storage/backup safety; remaining partial API items stay open. No new dependency or functionality removal.
