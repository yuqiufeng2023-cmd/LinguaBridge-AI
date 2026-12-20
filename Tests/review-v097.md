# v0.9.7 stability changes
- Transactional history mutations; repeated failure notifications; stable live history batches retained on failure.
- Audio capture overflow latch; cancel instead of silently reporting a completed session, including concurrent finish/reverse.
- Only acknowledge Gemini end after transport send completes; unexpected OpenAI close is incomplete. An early Gemini turnComplete may still time out conservatively; real API integration required.
- 2000-character prompt editor limit and count; cloud model list timeout 45 seconds; generation/local timeout unchanged.
- Clear screen keeps existing semantics; protocol without utterance IDs cannot reliably classify late captions. No automatic reconnect on clear.
- No broad state-machine/OCR refactor or deferred history writes in this release to limit regression and data-loss risk.
