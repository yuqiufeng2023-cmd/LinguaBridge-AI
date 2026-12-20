# LinguaBridge AI v0.9.11 Build 110 Stage 8C

## Scope and implementation
- Incremental update of the Stage 8B archive; changes limited to the main-app RegionCaptureView, portable PositionedTranslation policy, documentation and tests. No changes to ReplayKit extension network behavior, PiP coexistence authorization, build number, entitlements, or other media modules.
- Introduce host-memory latest-caption relay keyed by capture session and translation generation. Normalizes Unicode/whitespace, verifies exact source match, bounds source/output to 4,096 UTF-8 bytes through RegionSubtitleGate, rejects malformed timestamps and stale frames, uses both wall time and monotonic uptime for a maximum 4-second freshness lease. Repeated polling of an unchanged frame cannot renew the lease. No disk history or shared credentials.
- Frontend displays only current relay caption, removes it on invalid capture or foreground exit; suppresses raw diagnostic OCR text while translation is active. The one-shot real-caption PiP handoff must also match a fresh capture snapshot and still stops capture first; 20-second foreground preview restriction is unchanged.
- Best-effort feedback guard: display existing OCR marker alongside current caption, reject recognized markers and normalized source exactly matching last displayed translation. Memory holds only the latest caption and last output, cleared on full session reset. A cropped/partial overlay or translated substring can evade this guard; exact-match legitimate text may also be suppressed. No guarantee of preventing feedback, and simultaneous real-caption PiP and capture are not enabled.
- Before invoking an engine, re-read mailbox and verify capture configuration, source, outstanding request identity, foreground and generation. Repeat after Apple language-pack check; abandon obsolete request rather than issuing it. This cannot undo a network request already in flight; existing cancellation and completion guards remain. Cloud confirmation is pinned to selected engine value and capture UUID, invalidated on cancel/scene exit. Apple translation still uses host foreground session; no new background execution mechanism.

## Verification
- Added Build110Stage8CSmoke.swift (compiles exact portable production code): session and generation isolation, both clocks, invalid text/time, exact feedback comparison, no lease refresh on 1,000 identical polls, obsolete request abandonment and retry, 172,800 caption updates simulating 24 hours.
- All 25 production Swift files passed Swift parser; project and five configuration files pass plutil. This is Linux syntax and portable testing only, not Apple SDK type-checking.
- See Stage 8C test log for full regression outcome.

## Remaining limits / next steps
- No actual background OCR translation-to-PiP stream yet. Stage 8B synthetic coexistence test still requires iOS device verification; no permission or scheduling guarantee from ReplayKit/AVKit. Apple Translation background support is unverified. No silent audio keepalive or background API requests added.
- Foreground polling and UI timing are best effort; a suspended process may leave stale system PiP imagery. Real PiP still requires capture shutdown and foreground. Screen OCR may read the host's UI; exact output/marker filtering is incomplete. Do not treat it as permission for unrestricted concurrent capture. Avoid private screens.
- Real device testing: Apple and one explicitly approved cloud engine, rapid subtitle changes, unchanged subtitle, source matching output, crop excluding marker, clock changes, app switch/return, broadcast stop, stale response, provider change during consent, denied App Group, and existing Stage 8B coexistence test. Verify no real subtitle enters the synthetic diagnostic. No Xcode build, signing, iOS 18–27 device testing, real cloud API call, or GitHub upload performed.

Full portable regression exit status: 0 (passed).
