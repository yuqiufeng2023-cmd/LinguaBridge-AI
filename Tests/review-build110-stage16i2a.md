# Stage 16I-2A — independent realtime inbound boundary repair
Baseline: Stage16I1 review ZIP; all 912 manifest hashes verified. User requested the previously identified outstanding issues be revisited after the final three-AI cross-review; this change does not implement Gemini session resumption, OpenAI session configuration echo validation, target-language allowlists, cross-store crash journaling or other outstanding work.

## Production changes
- Native Live receive loop checks generation/cancellation and rejects source, target, PCM, interruption and turn-end events before the ready state. Does not alter locked transcription path or existing ready acknowledgement semantics.
- Optional OpenAI PCM metadata: omitted fields continue to use existing defaults; explicitly malformed, null, Boolean, fractional or mismatched rate/channel values are rejected even for empty audio deltas. Gemini setupComplete must be an object; no automatic recovery on malformed input. No request retry or audio replay added.
- Scope: two production Swift files. Do not equate protocol parser tests with real WebSocket, Apple audio or device behavior.

## Verification this turn
- 82 direct production parser/policy assertions and 3 textual wiring checks passed.
- Existing LiveSmoke passed (includes PCM, nullable events, transcript safety, playback policy, locked transcription and retry checks); no vendor calls.
- 17 regression-runner and 31 bundle-policy tests passed. 26 production Swift syntax parses passed. Unified plan increased to 175 groups; not all run.
- No Xcode build, native tests, real API requests, GitHub upload or IPA. The earlier unresolved audit items are explicitly retained for final cross-review. Full controller mock integration and real readiness ordering remain unverified in this round.

## References
https://developers.openai.com/api/reference/resources/realtime/translation-server-events
https://developers.openai.com/api/docs/guides/realtime-translation
https://ai.google.dev/gemini-api/docs/live-api/session-management
