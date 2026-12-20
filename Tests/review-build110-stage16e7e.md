# Build110 Stage16E-7E — experimental foreground continuous cloud translation

Baseline: Stage16E7D full review ZIP, all 889 listed SHA-256 verified before edits. No GitHub push, Xcode compile, real provider requests or iOS device execution.

## Production changes
- Add an explicit per-session cloud consent dialog to the native probe, using the actual selected region/broadcast engine. HTTPS text providers only; no localChat or implicit fallback. No screen pixels, audio, disk output or network in the frame callback. The host sends stable source text and normal translation parameters (including applicable frozen terminology preferences), only after confirmation and the system selection. Consent does not cover future sessions. Probe flag remains disabled by default; ReplayKit, count-only, OCR-only, one-shot Apple and continuous Apple paths retained.
- Reuse RegionDynamicCloudAuthorization/RegionCloudConfiguration/TranslationAPI. Bind the real capture ID to consent, map the 12 supported language combinations from authorized IDs at transport boundary; verify current engine, provider configuration, key availability and value, preference snapshot and language from live Store/defaults, not just sheet snapshot. Recheck before each part and after transport. Foreground-only and current cue/deadline guards remain. A current paid failure stops the experiment; superseded cues cancel without replay. No raw provider error displayed. Authorization removed when ownership is released, pending consent cleared on leaving sheet/background.
- Single in-flight work, no waiting queue, at most one attempt per current stable producer cue; one-second cloud task-admission interval reuses existing policy. A task may contain multiple HTTP parts; this is not a request quota or monetary cap. Different later cue identities can generate new calls, even if text repeats. Cancellation is cooperative: already-submitted requests may still be charged. Publication invalidation does not free the native slot/media lease until completion. Existing four-second cue freshness and ten-second publication deadline remain. Real transport termination timing is unverified.
- Three production files changed: API.swift, RegionNativeCaptureProbe.swift, RegionCaptureView.swift. Unified test plan 172 groups, 8 shards. No additional dependency. No new background entitlement/mode or PiP.

## Verified in this turn
- Final new suite: 1,776 assertions using production portable policy and real API wrapper with a mocked URLProtocol transport, Swift 5 strict concurrency complete and warnings-as-errors. Includes 120 policy scenarios, session and language mismatch, request count, revoked preflight/postflight, supported 12 pair matrix for OpenAI Responses, Gemini native, DeepSeek Chat, unsupported pair rejection. No provider requests made. 20 static integration checks passed. Initial test-only Sendable annotation failed on Linux URLProtocol and was corrected. Transport uses fixtures, not proof of actual model compatibility.
- Older 3,600 lifecycle + 3,229 OCR + 3,615 single-shot + 2,416 continuous Apple assertions and their 57 static integration checks passed during development. Initial combined execution exceeded tool timeout; latter two rerun separately and passed. Final mapping change retested by new suite and updated file syntax parse. 67 policy checks passed (22 dependency, 9 SDK, 16 runner, 20 bundle). All 26 production source files parsed; three changed files parsed after final mapping update. None of these parses typechecks the disabled iOS conditional branch. Full 172 group suite not run.
- Xcode/xcrun unavailable here; native SDK check not executed. Real capture metadata, permissions, native typecheck, actual network cancellation/latency, feedback filtering and memory remain open. No claims of functional cross-app translation.

## References and implementation basis
- https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
- https://developer.apple.com/documentation/swift/task/cancel()
- Existing RegionDynamicCloudAuthorization, RegionCloudConfiguration, TranslationAPI, RegionDynamicReusePolicy and foreground continuous cue gate.

## Next
16E-7F: background capture lifecycle and continuous translation; 16E-7G: PiP. Do not enable by default without native SDK/device verification. Final Stage16I audit/compile remains pending.
