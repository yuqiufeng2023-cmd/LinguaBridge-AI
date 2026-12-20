# LinguaBridge AI v0.9.11 Build 110 — Stage 9S

Baseline: exact Stage 9R REVIEW ZIP; baseline manifest verified before editing. No changes to native player, permissions, providers, deployment target, build or signing.

## Reference design
Swift Async Algorithms cancellation test patterns (https://github.com/apple/swift-async-algorithms/blob/main/Tests/AsyncAlgorithmsTests/TestZip.swift), Swift cooperative cancellation and task-group drain semantics (https://docs.swift.org/swift-book/LanguageGuide/Concurrency.html), and AVAssetImageGenerator cancellation (https://developer.apple.com/documentation/avfoundation/avassetimagegenerator/cancelallcgimagegeneration()). Independent implementation; no third-party code or dependency imported.

## Production modifications
- `PositionedTranslation.swift`: `RegionVideoOperationWatch` owns one UUID ticket for a native local frame or OCR operation. Ten-second monotonic deadline; invalid clock, elapsed deadline, old or reset ticket reject completion. Late completion cannot clear a replacement ticket. This is a conservative single-operation watchdog threshold, not a limit on video length or translation duration.
- `RegionLiveVideo.swift`: independent foreground main-actor task checks the deadline every 250ms and clears stale visible caption/preview using existing frame evidence even if the scanning loop is awaiting a native call. A deadline failure revokes session, requests cancellation, clears caption and reports a terminal error. Deadline also checked immediately after native success/error; expired failures cannot enter 9R retry. Existing stop cancels watchdog and native generation, and Vision's existing cooperative cancellation path remains. Existing worker owner and security-scope retention remain until actual return; no replacement worker while draining. Normal stop, close, scene changes and scan completion clean up watchdog. Local frame/OCR only, no new network retries, cloud fallback or Apple language pack watchdog.

## Verification
Baseline SHA-256 verified. Stage 9S portable policy tests passed: 20,000 deadline/identity cycles and 1,000 stale caption/evidence sequences. Stage 9P, 9Q, 9R targeted production-policy regressions passed. 25 production Swift files parsed; shell scripts parsed. See test log. Full historic suite not run.

## Limits
No hard kill of native Vision/AVFoundation work: cancellation is cooperative and a hung worker can still block new work until it returns or app relaunch. Main actor scheduling or blocking synchronous cancellation may delay watchdog; no exact 250ms guarantee or background execution. Native SDK type-check, actual hang injection, playback lifecycle and energy/latency tests need iPhone/Xcode. No build, signing, actual API calls or GitHub push. Next: device test matrix and foreground lifecycle review; prioritize real integration verification over repeated simulated tests. Cross-app background live translation remains unfinished.
