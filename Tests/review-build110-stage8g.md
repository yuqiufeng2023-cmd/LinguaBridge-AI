# LinguaBridge AI v0.9.11 Build 110 Stage 8G

## Scope
Continue the recovered Stage 8F archive. Production changes only in PositionedTranslation.swift and RegionCaptureView.swift. No changes to build version, existing translation engines, native PiP, capture extension, audio/video pipelines, permissions or dependencies. No GitHub upload or Apple SDK build.

## Implementation
- A unique renderer owner is created after successful foreground translation authorization. New owner replaces prior display and consumer; updates and close requests with an obsolete owner do nothing. Invalidation removes text and owner. Authorization, foreground and session/generation are rechecked on every poll.
- Existing foreground diagnostic uses the bounded translated string, not an unbounded copy of relay caption. Both normal mailbox polls and accepted translation completions pass through refreshRelay, including its early clear return. Explicit stop, app leaving foreground, invalid config and view disappearance use cancelTranslation to invalidate the adapter.
- No persistence, new API traffic, source text or native rendering bridge. The existing overlay marker remains, and the original one-shot handoff continues to use its original relay and capture-stop gates. The 120-character / 2048 UTF-8-byte consumer limits affect the experimental foreground diagnostic, not source video duration or the existing one-shot handoff.
- Deadline enforced at each poll (normally 300 ms); main-thread suspension may delay actual visual removal. A consumer that permanently ends stays blank until translation is explicitly restarted. No claim of background capability or absolute real-time rendering guarantees.

## Validation
Portable Stage 8G test runs actual production adapter and consumer: unauthorized starts, owner replacement, stale callback/close isolation, duplicate polls at expiry, relay clear, fresh frame recovery, mismatched session/generation, foreground loss, authorization revocation, explicit close and 86,400 simulated updates. Stage 8C/8D/8F adjacent regressions passed. All 25 production Swift files parsed; five plist, entitlement and privacy files parsed. Full portable suite status recorded in accompanying log. Apple framework type checking, native renderer, physical device and real provider tests remain outstanding.

## Next
Device-test existing native one-shot/synthetic modes, then assess safe native rendering integration with explicit feedback suppression. Do not enable background real-caption translation or simultaneous real OCR and PiP before validating lifecycle and feedback controls.
