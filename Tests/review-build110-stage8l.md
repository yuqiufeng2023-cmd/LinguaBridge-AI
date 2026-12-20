# Build 110 Stage 8L — cumulative readiness audit and fail-closed migration

Baseline: Stage 8K complete archive. No project version, target, entitlement, translation engine, audio or video pipeline changes.

## Findings and fixes
1. Legacy extension compatibility: prior configurations used `region-config.json`, which older extensions could read even with a newer mailbox layout. The current isolated-mailbox protocol now uses `region-config-v2.json`. Legacy-only and mixed-generation configurations cannot authorize a new extension, supply a current mailbox or authorize standalone PiP. Explicit orphan cleanup removes both recognized configuration files and previous session artifacts. Upgrade app and embedded extension together; stop system broadcast and clear old configuration before rearming. Old binaries are not retroactively changed, and external legacy writers are not supported.
2. Foreground translation enablement: stale/paused/missing capture frames must not allow starting translation. Require a fresh running snapshot at confirmation/start, rerun the capture watchdog, recheck selected engine equality, and for cloud mode require the same still-pending approval after polling. A canceled or stale approval cannot enable a replacement provider or session. UI only offers enablement after a running snapshot. Native SwiftUI confirmation behavior is not executed by the portable tests.

## Verification
- All 38 groups in `Tests/run-linux-smoke.sh` passed in separate batches, with recorded exit code 0 for each group: initial 6; earlier 20; Stage 8A–8L 12. The initial sequential full-run hit the tool timeout, so its partial log is not a successful full-suite run. Subsequent batches cover every invocation in the script.
- `swift test`: 8 XCTest cases, 0 failures, exit 0. 25 production Swift files parsed; 5 property-list/entitlement/privacy files parsed; shell syntax checks passed.
- Stage 8L migration tests: old config and legacy mailbox cleanup, current file isolation, mixed-generation rejection, ownership-safe stop, corrupt current config cleanup. Tests use actual portable channel and filesystem. No native Apple SDK typecheck or runtime test; cloud UI gate source-reviewed only.
- No real network provider test, Xcode compilation, signing, upload or iPhone test. Simulated 24-hour tests are not physical endurance measurements.

## Native verification gate
Follow the Stage 8K device checklist. First build both app and embedded extension with matching App Group signing and verify migration (including legacy or corrupt files). On hardware verify explicit cloud consent, pause/stale/foreground changes while the dialog is open, provider changes and cancellation, and confirm no request starts without fresh data and current consent. Confirm native PiP, interruptions, ReplayKit lifecycle and memory/thermal behavior. Real concurrent OCR/PiP and background translation remain disabled until these gates can be validated.
