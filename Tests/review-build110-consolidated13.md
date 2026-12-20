# LinguaBridge AI v0.9.11 Build 110 — Consolidated 13 (Muse P2 follow-up)

2026-12-18. Baseline: exact Consolidated 12 ZIP. This is a focused review candidate, not an Xcode-compiled or signed release. No feature or existing file intentionally removed, no new dependency, no GitHub upload.

## Confirmed P2 fixes

| Muse ID | Source change | Evidence and remaining verification |
|---|---|---|
| NEW-L1 / U-07 | `LiveCaptureLoss` accumulates signed long-window debt, with recovery toward zero and overflow rejection. Absolute lifetime diagnostics, instantaneous and short-window limits remain unchanged. | Exact portable production protocol/controller test: four combinations of alternating +/-1 or +/-2 samples at 48 kHz/10 ms, each 720001 callbacks (2 hours plus boundary), both starting polarities; sustained +5/-5 ms/s still stop; old LiveSmoke and burst checks pass. Real Bluetooth/USB/AVAudioEngine drift remains unverified. |
| R-01 / U-17 | `RegionMailboxLockError.timedOut` distinguishes contention from descriptor/inode and write errors. Extension drops a contended publication, resets unpublished OCR observations, retries fresh evidence, ends after 8 consecutive publication timeouts or >=2 s between failed attempts. Start/claim/pause/resume have a bounded 0.5 s lock budget. Pending paused state is retried if further video callbacks arrive. | Real dual-process lock tests prove timeout classification, no overwrite, recovery after release, both contention limits and terminal idempotence; unsafe symlink rejected as non-contention. Source integration checked and Swift syntax parsed; ReplayKit implementation/device not executed. If no later callbacks arrive after a pause timeout, the pause retry cannot run; a permanently held lock can prevent writing the terminal mailbox, although the extension termination path still executes. Host freshness/lease behavior remains a native verification gate. |
| CI-01 / U-01 | Structural gate checks capability ownership exactly on host and extension, enabled values, both Debug/Release entitlement paths, group and bundle IDs, empty signing team and no native-test group. | 7 new mutation tests reject missing/swapped entitlement paths, capability moved to native tests or disabled, wrong group/team/bundle. 34 dependency tests pass. Actual signer and installed entitlements remain unverified. |

## Executed on Linux (Swift 6.2.1, language mode 5)

- Consolidated live reliability: exit 0, 2,934,083 checks (mostly loop iterations, not independent test cases); mocked native audio.
- Consolidated region smoke: exit 0, 12 dual-process arm/stop/publish races, real lock timeout/recovery, contention budget, terminal idempotence, symlink rejection, callback gate; static integration checks.
- Existing LiveSmoke: exit 0.
- Engineering/release/runner/SDK tests: 34 + 31 + 23 + 9 = 97 passed, each exit 0 on completed run. Initial concurrent runner execution was interrupted by outer timeout; a separate complete rerun passed 23/23. No interrupted execution counted as success.
- `swiftc -frontend -parse BroadcastOCR/SampleHandler.swift LinguaBridge/LiveProtocol.swift LinguaBridge/RegionCaptureChannel.swift`: exit 0; this is syntax parsing only, not Apple SDK typechecking.
- The 211-group plan is unchanged and not executed in full; 11 hosted XCTest methods (8 original + 3 added in C11) have not been executed here.

## Signing checklist (self-use / all-in-one re-signing)

- Check whether the purchased certificate/provisioning profiles authorize `group.com.linguabridge.ai.interpreter` for BOTH the main app and BroadcastOCR extension. Do not send private keys, passwords, certificate files or Team ID. The five group ID strings alone are sufficient for comparison.
- Both binaries must have the same authorized App Group; application-identifier, team-identifier and keychain-access-groups must match what their actual profiles allow, not arbitrary enabled entitlements. Main bundle ID `com.linguabridge.ai.interpreter`, extension `com.linguabridge.ai.interpreter.BroadcastOCR`. If using a different authorized group, deliberately synchronize four build settings, three Info.plist substitutions, both entitlement paths, `RegionCaptureChannel.defaultGroup`, release bundle validator, dependency gate and region smoke expectations. Verify installed host/extension round-trip and fallback with no group.

## Still open

Muse's directory fsync N-1 is a hypothesis; do not silently downgrade persistence before testing credential modification, restart recovery and directory fsync on iOS. The remaining P3 findings, E-01/E-02, U-14 dual-context interpreter, U-21 interpreter OCR retention, U-12 OSStatus, U-16 SSE chunk migration, and other residuals are not claimed fixed by C13. The full 135-item ledger has not been independently reclassified in this patch. No release-level closure is claimed. Next gate: targeted residual fixes, complete 211-group CI, unsigned Xcode build, 11 hosted XCTest, TSan, re-sign/install, device and real API validation.
