# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4 Fix 12C

Baseline: Fix 12B, archive manifest verified before editing. Scope: original tracker B-19 and C-17, specific audio and video numeric paths; broad items remain open for further audit/native testing.

## Production changes
- `LiveProtocol.swift`: new `LiveAudioGeometry` validates finite 8–384 kHz sample rates and positive input frames (at most 384,000), computes the rounded converted frame count with `UInt32(exactly:)`, and caps output including 32-frame slack at 384,032 before allocation. These are conservative per-callback application limits, not limits on a recording session. Ordinary frame capacity formula unchanged.
- `Live.swift`: validate input rate on setup; ignore zero-frame callbacks; verify callback format against converter input and validate capacity before allocation or conversion; stop through existing capture-loss path with explicit error on unexpected format/geometry. No automatic replay or new network request. This does not guarantee seamless native hardware route switching.
- `MediaSubtitle.swift`: `MediaPlaybackClock.seekPosition` rejects NaN and infinity, bounds finite slider input to the media timeline, and uses a failable integer conversion.
- `LiveVideoAudio.swift`: reuse confirmed playback clock in the legacy clock path, preserving last position if the native item is not ready or timestamp is invalid. Use validated seek helper rather than direct `Int($0)`.
- Added targeted regression to CI's final shard; no new dependencies or feature removal.

## References consulted
- Apple TN3136: https://developer.apple.com/documentation/technotes/tn3136-avaudioconverter-performing-sample-rate-conversions
- Apple Swift integer conversion: https://developer.apple.com/documentation/swift/int/init(exactly:)-7qdwf
- Apple PCM buffer capacity: https://developer.apple.com/documentation/avfaudio/avaudiopcmbuffer/framecapacity
- Reused project's existing MediaPlaybackClock implementation and capture loss path. No external code copied.

## Executed verification
- Baseline SHA-256 manifest passed before modifications.
- Fix12C targeted test: 1,181 portable assertions + 8 source integration checks; Swift 5 mode, strict concurrency complete, warnings as errors, exit 0. Includes 144 normal resampling geometries, invalid rates, frame caps, and seek/clock values. Native callback format rejection is source-checked, not exercised with native audio buffers.
- Fix4: 9,493 assertions, exit 0.
- Fix11D: 34 assertions + 11 source checks, exit 0.
- Stage16D4B: 12,098 assertions (production controller with tagged simulated PCM), exit 0.
- All 26 production Swift files parsed successfully with swiftc -frontend -parse. This is not an iOS SDK type-check or Xcode build.
- Logs under Tests/stage16i4fix12c-evidence. Original 135-entry tracker retained unchanged.

## Remaining limits
The changes guard specific conversion and clock paths; no claim that all numeric or timestamp arithmetic is now audited. Input rates outside the chosen bounds and unusually large callbacks intentionally fail closed. Native audio route changes, actual capture timing, video seeking and media failure recovery require iPhone testing. Full 176-group post-fix regression has not been run. No GitHub upload, IPA, real API test or native compilation performed. Next review remaining timestamp arithmetic (including cumulative capture counters, media word ranges and broadcast metadata) against the original audit tracker.
