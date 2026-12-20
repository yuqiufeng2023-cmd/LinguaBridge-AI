# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4 Fix 12E

Baseline: Fix 12D; all 1,782 listed baseline SHA-256 entries verified before editing. Focus: D-04 cross-provider recovery; no claim that all 135 original audit items are closed.

## Confirmed defects and changes
- Baseline probe reproduced `.retry` for HTTP 429 with `retry-after-ms: 3000`, despite the first automatic retry waiting only one second. Baseline also classified a 503 without a structured error envelope as `.retry`.
- `LinguaBridge/API.swift`: honor both `Retry-After` and the nonstandard `retry-after-ms` if present; any malformed/longer-than-one-second hint pauses rather than replaying early. Accept milliseconds as unsigned ASCII integer only; reject overflow, fractions, and ambiguous comma-separated values. Normalize surrounding whitespace/case of `x-should-retry`; any supplied value other than true vetoes automatic retry. A true header cannot override billing/quota or otherwise nonretryable status.
- 503 without nonempty machine-readable error code/type/status/details.error_code now fails the current segment without automatic retry, rather than assuming a gateway/empty/malformed response confirms rejection. Valid structured 503 handling and existing bounded retry schedule are retained. A structured error does not prove upstream execution or billing status; this reduces risk, not an exactly-once billing guarantee.
- Both JSON and SSE routes use the common recovery classifier. No automatic replay for ambiguous timeout, disconnection, multipart partial success or other previously nonretryable statuses was added. Existing 429 quota protection remains unchanged.
- Update Stage16B2's existing delay fixtures to use structured UNAVAILABLE and add the missing-envelope assertion; no production test bypass. Add focused regression to existing final CI shard. No added dependency or removed feature.

## References consulted
- OpenAI SDK retry header handling: https://github.com/openai/openai-python/blob/main/src/openai/_base_client.py
- HTTP semantics and non-idempotent retry: https://datatracker.ietf.org/doc/html/rfc9110#section-9.2.2
- OpenAI error codes: https://developers.openai.com/api/docs/guides/error-codes
- DeepSeek status codes: https://api-docs.deepseek.com/quick_start/error_codes/

## Executed verification
- Baseline production API probe reproduced both defects (see baseline-reproduction.log).
- Focused Fix12E: 408 assertions, exit 0, Swift 5 mode, strict concurrency complete, warnings as errors. Includes 5 provider configurations, two conflicting delay hints, invalid milliseconds, veto and quota precedence, missing structured overload, 7 injected HTTP failures and one success. URLProtocol intercepts all requests; no paid API requests.
- Stage16B2: 52 direct production API / fixture assertions, exit 0 (includes updated structured fixtures).
- Stage9G: exit 0; existing JSON/SSE fixtures, bounded response size, no partial replay, cancellation, TLS and strict Retry-After.
- Locked controller smoke: exit 0; actual portable controller code with native audio mocks and local HTTP fixtures, bounded 503 retry, 500 non-replay, multipart no replay, 401 pause, watchdog and next-segment recovery.
- 26 production Swift files parsed successfully (syntax only, not Xcode type checking). Original audit tracker byte-identical. Evidence: Tests/stage16i4fix12e-evidence.

## Remaining limits / behavior choices
- Conservative pauses on server waits above one second, malformed delay/veto, and no retry on missing structured 503; user can manually resume. Some legitimate transient failures may therefore require manual action or leave a segment untranslated; original text retained by existing controller behavior. No general retry-policy rewrite, no claim of exactly-once billing, no changes to underlying URLSession transport retries or real-time WebSocket recovery.
- Native URLSession.AsyncBytes, actual OpenAI/Gemini/DeepSeek/Claude servers and fee records not exercised; portable fixture tests do not establish native integration. Full 176-group post-fix regression and the remaining audit review, Xcode build, iPhone test, IPA and GitHub upload remain outstanding.
