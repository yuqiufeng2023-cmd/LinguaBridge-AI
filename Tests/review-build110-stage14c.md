# Stage 14C — bounded native realtime reconnect

Base: complete Stage 14B ZIP. Source and target language modes, build 110 / v0.9.11, signing, dependencies and API retry classification unchanged.

## References (design inspiration; no copied code)
- RFC 6455 §7.2.3: https://www.rfc-editor.org/rfc/rfc6455.html
- AWS retry with backoff: https://docs.aws.amazon.com/prescriptive-guidance/latest/cloud-design-patterns/retry-backoff.html
- AWS bounded retries: https://docs.aws.amazon.com/wellarchitected/latest/framework/rel_mitigate_interaction_failure_limit_retries.html

## Changes
The native realtime controller injects uniform jitter in [0,1] seconds into its existing two reconnect waits (2–3 s and 4–5 s). The deterministic policy default remains zero for older callers/fixtures. Reject invalid jitter; require enough shared session time for the chosen wait and handshake. A delayed wake is checked again before starting a new connection or taking audio ownership. A failed recovery handshake did not start new recording, so it does not append another interruption marker; a later outage after a successful connection can add its own marker. Publish the caption refresh after inserting the marker. Explicitly state that interrupted audio will not be replayed. Existing generation, cancellation, audio stop, caption capacity and ten-minute budget guards remain. Fixed-language transcription/text translation and automatic bidirectional modes retain stop-on-disconnect; no new API replay, reachability monitor or keepalive is added. Existing 429/503 and ambiguous post-send failure handling is unchanged; provider billing cannot be guaranteed.

## Evidence and limits
New Stage 14C fixture: 6,006 jitter/budget checks plus invalid jitter and unsafe error cases; mocked production controller verifies gap marker, confirmed captions, cancellation, and delayed wake budget expiration. 9K historical mocked handshake/cancellation checks passed. All 25 production Swift files parsed; 55 scripts syntax-checked; project and five plist/entitlement/privacy files passed plutil. Parallel historical batch hit environment time limit; 9G, locked controller, stream transport and 14A did not produce completed exit records; 14B and full portable review did not start in that batch. These are not counted as passes or failures. Earlier results are preserved as historical evidence only. No Xcode/iOS SDK compilation, live service or device/network-handoff testing; no GitHub upload. See test log and checklist. Random delay is a deliberate bounded design choice, not empirically tuned.
