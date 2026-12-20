# Build 110 Stage 16B-2 — API recovery and compatibility

Baseline: immutable Stage16B1 review ZIP. This patch is a partial implementation of Stage16B, not a release or full resolution of the three audits.

## Production changes
- `TranslationRecovery.response`: checks machine-readable code/type/status/details, gives account limits precedence, supports explicit Claude ramp limits and official Claude 529 overloaded_error, honors x-should-retry:false, and parses IMF-fixdate Retry-After in addition to integer seconds. Ambiguous Claude/Gemini 429 remains paused. Retry-After >1 second pauses, consistent with existing first retry delay. Existing two-retry policy is unchanged. Ambiguous post-submit 408/409/500/502/504, timeout and connection loss are not automatically replayed. Existing 503 behavior retained; bounded error body handling now also applies to 529. No claim that a retry is always free.
- `chatText` accepts ordered text-part arrays and strings in both Chat parsers. Refusal, tools, media and malformed content fail closed. Existing cumulative secret checks remain; test covers secret split across parts.
- Claude completion errors distinguish refusal, context/output limits, pause and tool calls without displaying raw vendor messages. Existing output-limit wording preserved for regression compatibility.
- Official OpenAI text model selection/list filters known dedicated non-text families. Unknown and custom gateway model IDs are retained; other vendors' metadata-based filtering remains pending.
- Added direct API.swift fixture tests to CI and local smoke entry. Audit tracker updated without declaring partial issues closed.

## Verification
- Stage16B2: 51 direct production API / HTTP fixture assertions passed.
- Stage16B1: 66 direct API assertions passed.
- APISmoke: passed after preserving previous output-limit wording (first run failed a message assertion).
- StreamTransportSmoke: passed using test-only byte adapter, not native Apple transport.
- Stage9G: passed using test-only transport/controller adapters; includes 10,000 budget, 30,000 retry boundary and 96 DNS cases.
- Python build policy tests: 55 passed. Swift parser accepted all 25 production files; API.swift typechecked on Linux.

## Official sources
- https://developers.openai.com/api/docs/guides/error-codes
- https://developers.openai.com/api/docs/guides/rate-limits
- https://developers.openai.com/api/docs/models
- https://platform.claude.com/docs/en/api/errors
- https://ai.google.dev/gemini-api/docs/troubleshooting
- https://openrouter.ai/docs/api/api-reference/chat/send-chat-completion-request

## Remaining work
No real API, Xcode build, signing, iOS runtime or full historical regression run. API timeout policy still 180 seconds; live controller has its existing deadline but actual native cancellation requires testing. Need per-context deadline, bounded jitter/long-rate-limit UX if appropriate, further streaming performance and vendor model metadata checks. Keep DeepSeek low-latency non-thinking policy and existing locked transcription protocol; do not silently change billing or privacy semantics. Stage16C data storage/backup transaction follows remaining API checks.
