# Build110 Stage16H-2 — Strict concurrency and portable warning gate

Baseline: Stage16H1 review ZIP (856 files; no original path removed). No Xcode, real vendor requests, GitHub push or native execution.

## Changes
- Enabled `SWIFT_STRICT_CONCURRENCY = complete` in all eight project/target Debug/Release configurations, retaining Swift 5 language mode. The dependency validator rejects missing, weakened or duplicate concurrency settings and premature global warning-as-error settings. Four additional mutation tests.
- Reproduced LocalJSONStorage.shared non-Sendable warning on nine portable production files; strict compilation of the executable also exposed two callback isolation diagnostics (preview and dynamic cloud authorization). The storage now has an immutable path, private UserDefaults and a per-instance recursive lock; reads, writes and load/migrate/save sequences are serialized. UserDefaults is documented thread-safe. Replaced the two direct accesses to defaults by a guarded method. Reject negative and Int.max size limits. This is not a cross-process transaction or a lock across different instances. Main-actor disk I/O remains a performance issue, and lock contention needs native measurement. Unchecked Sendable is restricted to this manually synchronized storage class, not added broadly to suppress warnings.
- Explicit main-actor Sendable callbacks in the translation API and its caller chains for preview, progress and per-part authorization. No additional network calls or retries. SwiftUI/Darwin framework paths need real SDK checking.
- New portable regression script uses strict complete plus warnings-as-errors on API, LiveProtocol, SegmentQueue, PhraseTools, Backup, HistoryTools, PositionedTranslation, RegionCaptureChannel, MediaSubtitle and compiles/runs the production storage test. Added to unified plan (170 groups, same 8 shards). Not all 170 executed this turn.
- B-09 remains open: SpeechRequestRouter holds a lock over native append; moving the call outside the lock without redesign risks ordering/endAudio races. Actual AVFoundation/Speech contention and audio callback correctness require native tests. ScreenCaptureKit experiment untouched; remaining functionality deferred by user request.

## Fresh verification
- Linux Swift 6.2.1, Swift 5 mode: strict typecheck of 9 production files, warning-free compile/run of new smoke; 64 real concurrent migration/save races (192 checks), 64 independent keys, 64 shared reads, 4 invalid limit rejections, final value check = 325 assertions. This is controlled local file concurrency, not Thread Sanitizer or iOS proof.
- Fresh 8/8 targeted regression groups: UsageSmoke, 16C1/2/3, stream transport, 16E4, 16F4, 16G4; full locked-controller smoke independently passed (platform fixtures). Logs included. 67 policy tests (16 runner + 20 bundle + 9 SDK fixtures + 22 dependencies). 26 production files and one native test source parsed. Native XCTest source strict typechecked against Linux testable API/LiveProtocol/SegmentQueue module, not executed on iOS.
- Preserve all 856 original paths. Existing historical manifests retained as historical snapshots; new manifest covers current snapshot. No new dependencies or user-facing feature removal.

## References
- https://www.swift.org/migration/documentation/swift-6-concurrency-migration-guide/enabledataracesafety/
- https://developer.apple.com/documentation/swift/adoptingswift6
- https://developer.apple.com/documentation/foundation/userdefaults

## Remaining
Native Xcode strict diagnostics, UI and device test coverage, complete 170-group run, memory and thread contention on hardware, remaining tracker items and ScreenCaptureKit continuation. No global Swift 6 upgrade or native warnings-as-errors until warnings have been reviewed. Next: final ScreenCaptureKit follow-up, then Stage16I strict build preparation and review.
