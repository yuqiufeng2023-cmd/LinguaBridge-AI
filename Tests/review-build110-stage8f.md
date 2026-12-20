# LinguaBridge AI v0.9.11 Build 110 Stage 8F

## Scope
Continues the Stage 8E source archive. Production changes confined to `LinguaBridge/PositionedTranslation.swift`. No new framework, decoder, network route, background entitlement, native UI or capture permission. Build number retained.

## Implementation
- Added `RegionPiPCaptionConsumer`, an isolated in-memory, foreground-only contract that polls the existing validated `RegionCaptionRelay` and exposes only translated text (no OCR source, credential, provider, or disk transcript).
- Each consumer is bound to one session ID and translation-generation ID. A changed identity, revoked explicit review authorization, foreground loss, nonfinite time, or backward wall/uptime clock ends the consumer permanently. A new review session must create a new consumer.
- Effective expiry is the minimum of the relay's original monotonic expiry and remaining four-second source-frame freshness; duplicate polls can only shorten it. At exact expiry the output is removed. Explicit clear and relay clear prevent a previously observed frame from reappearing, and a rejected newer oversized frame advances the high-water mark. No cumulative session duration cap or refresh-on-read behavior.
- At most one translated display string and fixed-size timing metadata are retained. The consumer rejects input above 2048 UTF-8 bytes and clips valid display text to 120 Swift characters, including ellipsis. These are conservative prototype data bounds, not video length limits. The existing relay has its own 4096-byte normalization bound; the new contract is not wired to existing production rendering.

## Verification
- New portable regression exercises expiry, duplicate polling, clear, stale replay, display bounds, rejected-frame replacement, recovery with fresh frames, authorization, generation/session mismatch, foreground loss, invalid clocks, and 86,400 simulated updates over 24 hours. An initial strengthened test failed because an oversized fixture exceeded the upstream relay's 4096-byte normalization limit and never reached the consumer; reduced the consumer's prototype input limit to 2048 bytes and corrected the fixture to exercise the actual consumer boundary. Re-run passed.
- Production Swift parser checks: 24 main-target files and 1 ReplayKit extension file; property-list, entitlements and privacy-manifest parsing passed. This is syntax validation, not Apple SDK type-checking.
- See regression log for final portable suite result.

## Remaining limits / next step
No Xcode build, signing, iPhone run, cloud API calls or GitHub upload. The real-caption consumer is a tested portable component, not a native renderer or proof of simultaneous cross-app translation. Native real-caption PiP remains limited to the separate existing foreground one-shot preview; the simultaneous synthetic diagnostic contains no real text. Next: connect the contract to a controlled foreground-only renderer adapter with explicit ownership/clear/expiry tests; do not enable simultaneous capture or background rendering until device validation and feedback-loop controls are established.

Full portable regression reached its final PASS under set -e; numeric process exit code was not captured.
