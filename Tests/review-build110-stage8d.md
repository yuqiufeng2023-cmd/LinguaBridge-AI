# LinguaBridge AI v0.9.11 Build 110 Stage 8D

## Scope
Incremental modification of the recovered Stage 8C source archive. Production changes confined to `LinguaBridge/PositionedTranslation.swift`. No additional decoder, SDK, permission, background execution path, cloud service or media workflow introduced. Build number retained.

## Findings and changes
- Stage 8C used the visible caption itself as the duplicate-frame guard. Clearing it also removed the guard; a duplicate mailbox frame could reacquire a freshness lease. The relay now retains one last-accepted record in memory across display clears. Same-frame repeats cannot republish a cleared caption, and conflicting output on the same frame clears it. Older timestamps are rejected within the session/generation. A newer valid frame or full reset allows recovery.
- The monotonic deadline was computed from receipt rather than frame age. A delayed frame could receive an excessive lease when wall time was adjusted. The new deadline is receipt uptime plus the remaining portion of the four-second freshness window, while the existing wall-clock validation is retained.
- Full reset clears both the visible caption and the last-accepted record. No disk transcript or image/audio storage added. This is a conservative safety trade-off: a same-timestamp correction waits for a new frame.

## Verification
New Stage 8D smoke test covers residual lease, wall-clock rollback, expiry, clearing, stale replay, conflicting output, newer-frame recovery and full reset. Existing Stage 8C test covers 172,800 simulated updates and 1,000 repeated polls. Both compiled and passed on Linux against actual production policy code. All production Swift files passed parser checks; this does not establish Apple SDK type-checking or device behavior.

## Remaining limits
No iOS SDK build, signing, iPhone test, actual cloud call or GitHub upload in this stage. Real concurrent cross-app OCR and translated PiP display remain unfinished; only host foreground relay and synthetic coexistence diagnostics exist. The existing 20-second one-shot real-caption preview limit is separate from ongoing translation, which has no fixed session duration cap. Clock discontinuities, capture/overlay feedback and background suspension still require real-device checks. Next proposed milestone: verify capture-to-renderer lifecycle and bounded diagnostic transitions before enabling real concurrent PiP.

Full portable regression exit status: 0 (passed).
