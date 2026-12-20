# LinguaBridge AI v0.9.11 Build 110 — Stage 9P

Baseline: exact Stage 9O REVIEW ZIP. Its SHA-256 manifest was checked before editing. All existing paths retained. No version, deployment target, permissions, native player, provider defaults, dependencies or signing changes.

## Reference design
- RxSwift examples describe switching to the latest asynchronous operation: https://github.com/ReactiveX/RxSwift/blob/main/Documentation/Examples.md .
- Apple Swift Async Algorithms debounce guide: https://github.com/apple/swift-async-algorithms/blob/main/Sources/AsyncAlgorithms/AsyncAlgorithms.docc/Guides/Debounce.md . Existing two-observation confirmation is retained instead of introducing a new fixed delay.
- R5 candidate README describes strict revision isolation for OCR; 9N already integrates producer cue identity for cross-app capture. This stage extends strict revision to in-app video OCR and active cancellation to both paths. No third-party implementation or dependency copied. Other candidate merges remain subject to individual review.

## Production modifications
- `PositionedTranslation.swift`: opt-in strict local source revision for the video gate, distinguishing A→B→A even with identical text. Reject stale replies from cache and display. Keep outstanding slot until matching finish/fail. Preserve previously accepted cache entries (bounded 128) and legacy standalone behavior. `RegionCaptureConsumer.needsCancellation` detects invalidated cue revision, changed source or missing cue in strict capture mode.
- `RegionCaptureView.swift`: on invalidated OCR request cancel the running Swift task without canceling the authorized capture run. Keep worker/child ownership and request slot until task defer, which clears only matching request/generation. Existing lifecycle revocation, per-part checks and final identity checks remain.
- `RegionLiveVideo.swift`: strict local revision and active cancellation on observed changed/empty/stale frame. Cloud authorization rechecked before each part (session, foreground, revision, provider, key, preferences). No replacement worker until previous task exits; final result checked again. Cancellation is not treated as provider failure. No new player or total playback-duration limit.

## Verification
New 9P portable test passed: 20,000 strict cue revision cycles, stale cache exclusion, valid cached translations, identical-text producer cue replacement, late cleanup isolation, cooperative task cancellation and drain. Existing 6B, 6D, 9H (mock HTTP and mailbox), 9N, 9O and 8X targeted tests passed. All production Swift parser checks and shell syntax checks passed. See `build110-stage9p-test.log`.

## Limits
Swift cancellation is cooperative; a request already received by the provider may complete and be billed. Native Apple translation worker termination, actual transport cancellation latency, resource and cost improvement are not verified. Rapid OCR noise may cancel useful work; existing two-frame confirmation prevents dispatch on single-frame noise but does not prevent cancellation on it. A transition that occurs entirely between samples may be missed. In-app video pause/seek behavior is otherwise unchanged. The native SwiftUI host modifications have been parsed, not type-checked against Apple SDK. No full historical suite, Xcode/iOS build, signing, iPhone test, actual cloud call or GitHub push. Cross-app background translation remains unfinished; iOS 18–27 is a compatibility target, not a verified range. Next: review cancellation churn and recovery under intermittent recognition without weakening cue identity checks.
