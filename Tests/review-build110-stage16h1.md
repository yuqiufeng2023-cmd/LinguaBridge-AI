# Build110 Stage16H-1 — Test infrastructure and regression coverage

Baseline: Stage16G4 review ZIP, all 836 manifest entries verified before changes. No app or extension Swift source modified; all 26 production source files unchanged. No real API request, GitHub push, or Xcode build.

## Changes
- Unified 169 regression groups: exact 135-group Stage14F plan plus the Stage15C script and all 33 Stage16 scripts (including the separate replay test). Preserve historical plans. CI runs eight non-overlapping shards of at most 22 groups. This replaces the previous 34 extra scripts concentrated in one shard. The unified plan is not a full-pass result.
- Runner records per-phase configured timeouts; CI uses 240 s for standalone compile/run and 360 s for scripts. Historical default limits are preserved. Timeout remains non-success and kills the process group. CI regression job timeout is 75 min, build job 60 min; increased runner count and budgets may increase CI minutes.
- Added hosted `LinguaBridgeNativeTests` XCTest target, App Debug testability, scheme test selection, source/host configuration validation, and five test methods referencing the actual app module. These cover queue ownership, heartbeat callback isolation, split secret detection, offline speech policy, and bounded JSON rejected-save preservation. No microphone, real network, or vendor credential is used by these test methods. The JSON test covers a rejected oversized save, not a physical disk-write failure.
- `Scripts/test-ios.sh` requires a real Xcode installation and an available iPhone simulator running iOS >=18. It preserves xcresult/logs, uses the pinned package, and fails closed if native tests cannot run or do not report the expected five successful tests. Integrated before unsigned packaging; no test bundle embedded in the shipping app. Actual simulator signing/install, scheme loading and log format remain to be verified on Mac. `CODE_SIGNING_ALLOWED=NO` is a simulator-only test assumption.
- App/extension production behavior unchanged. No new dependencies. No changes to the ScreenCaptureKit experiment; per user instruction remaining work deferred until final patch.

## Fresh local verification
- Regression retest (three exact groups): `run-locked-controller-smoke`, `run-stage16d7-smoke`, `run-stage16e5-smoke`: 3/3 passed. The first is the previously timed-out full controller simulation; the latter two verify playback handoff and scene capture policies. These are not native iOS executions. Raw fresh logs and summary in `stage16h1-evidence/`.
- Python build policy/mutation fixtures: 16 regression runner, 20 release bundle, 9 SDK preflight fixture, 18 dependency checks = 63/63 passed. Initial timeout test too short for concurrent quick process; changed it to isolated intentional timeout. Initial dependency fixture mutated newly added test target not covered by validator; added native target config/host/source checks and mutation tests, reran all four successfully. SDK fixture success is not a real SDK result.
- `swift test --scratch-path ...`: 8/8 existing portable SegmentQueue XCTest methods passed (Linux). New native XCTest source typechecked against a Linux-compiled testable module containing the exact API, LiveProtocol and SegmentQueue files. Native methods not executed.
- 26 production Swift and 1 native test Swift files parsed; shell syntax, YAML parse, workflow coverage and project/scheme wiring checks passed. Native script invoked locally and returned 2, correctly blocked due to missing Xcode. No all-169-group execution in this turn.

## Sources
- https://developer.apple.com/documentation/xcode/adding-tests-to-your-xcode-project
- https://developer.apple.com/documentation/xcode/running-tests-and-interpreting-results
- https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax

## Remaining
Stage16H2: strict concurrency/warning audit, failure evidence completeness, iOS UI/native coverage plan and review of remaining tracker items; Stage16E follow-up before final compilation. Device-level verification (microphone, AEC, PiP, Speech, Translation, media, UI and App Group) remains open. The native test target is an infrastructure milestone, not proof of a successful Xcode build. No GitHub push or CI trigger.
