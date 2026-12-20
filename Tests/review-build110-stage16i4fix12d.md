# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4 Fix 12D

Baseline: Fix 12C, all baseline manifest entries verified before editing. Scope: numerical boundaries relevant to C-10, C-17 and E-22; these broad audit items remain open for native validation.

## Production changes
- `LiveProtocol.swift`: use checked additions for input frame/window totals and capture/transmit byte counts; reject negative byte counts without mutating totals; protect missing timestamp counters. Byte recording returns success/failure, keeping normal accounting exact. No new session duration cap.
- `Live.swift`: check byte recording result in capture and both locked audio sending paths, report capture loss or throw a clear error instead of proceeding after failed accounting.
- `MediaSubtitle.swift`: validate window ordering, nonnegative start and maximum span before word ownership arithmetic. Preserve half-open midpoint ownership and existing recognition padding for valid windows.
- `RegionCaptureChannel.swift` and `BroadcastOCR/SampleHandler.swift`: accept only exactly representable screen orientation codes 1–8; reject fractional and wrapping values before constructing the native orientation. Existing frame gate and capture authorization unchanged.
- Add new focused portable test to existing CI final shard. No added dependency or removed feature.

## References consulted
- https://developer.apple.com/documentation/swift/int/addingreportingoverflow(_:)
- https://developer.apple.com/documentation/swift/numeric/init(exactly:)
- https://developer.apple.com/documentation/replaykit/rpvideosampleorientationkey
- Reused existing timestamp deviation checks, capture loss path and half-open window policy; no external source code copied.

## Executed verification
- Focused Fix12D: 3,044 assertions + 4 source integration checks, exit 0. Swift 5 mode, strict concurrency complete, warnings as errors. Includes artificial near-Int.max accounting inputs, invalid windows, near-Int.max valid word windows and malformed orientation metadata. These are boundary simulations, not evidence that a real long recording approaches Int.max.
- Stage14A smoke script: exit 0, including 60,000 simulated audio callbacks and 1,000 failure/drain checks.
- Fix12C smoke script: exit 0, 1,181 assertions and 8 source checks.
- Stage11T core smoke executable: exit 0, including 691,200 frame admissions, 20,000 fresh-frame scenarios and 50,000 cache hits. Only the core executable was run, not the script's nested historical suite.
- All 26 production Swift files parsed successfully with swiftc -frontend -parse. This is not native SDK type checking or compilation.
- Evidence: Tests/stage16i4fix12d-evidence. Original 135-entry tracker unchanged. The initial focused build exposed a local variable name collision, corrected before the successful test run.

## Remaining limits
The new checks protect specific numeric paths; no claim that real-time timestamp drift, native ReplayKit metadata delivery, native microphone routes or all media timeline calculations are completely resolved. Full 176-group post-fix regression remains outstanding. No Xcode build, actual API test, iPhone test, IPA or GitHub upload performed.
