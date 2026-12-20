# Stage 14B — bounded scratch reuse

Base: complete Stage 14A ZIP, SHA-256 verified before edits. Build/version and signing unchanged (0.9.11 / 110). References (design inspiration, no copied code/dependency):
- https://github.com/apple/swift-nio/blob/main/Sources/NIOPosix/SelectableEventLoop.swift — bounded pool lifetime.
- https://github.com/apple/swift-nio/blob/main/docs/debugging-allocations.md — distinguish allocation count from leaks.
- https://developer.apple.com/documentation/avfaudio/avaudiopcmbuffer — capacity and valid frame length.
- https://developer.apple.com/documentation/technotes/tn3136-avaudioconverter-performing-sample-rate-conversions — conversion buffer lifetime.

## Change
`LiveCaptureScratch` holds one exact-capacity buffer per tap generation, externally serialized by the existing converter lock. Capacities >8192 frames use transient buffers and do not evict the cache. Zero capacity is rejected. Capacity changes drop the prior cache before allocating; failed allocations retain the existing failure path. `Live.swift` resets frameLength to zero before each use, retaining original conversion capacity, rate, input supply and error checks. `yieldPCM` still synchronously copies valid bytes to Data before unlock. Tail drain has its original independent buffers; no new background timer, network call, or dependency. The unchecked Sendable contract is external serialization, not independent thread safety. The scratch object is captured by the tap, not a global cache; it may remain alive until an admitted callback exits after removal.

## Evidence and limits
60,000 equal-capacity simulated callbacks: one scratch allocation, valid frame lengths reset each time, copied data independent. 1,000 varying capacities and checks for zero, 8192, 8193, allocation failure, teardown. Tests use FakePCM rather than AVFoundation. Exact-capacity reuse deliberately avoids changing conversion geometry; alternating sizes may still allocate every time. Retained PCM payload max 16 KiB plus framework/object overhead; this is not a bound on total memory or temporary allocation. No claims of actual battery, latency or RAM reduction. No changes to OCR/video/PiP; reviewed existing bounded paths, reran 12A–12C. Existing duration limits unchanged.

Nine related regression groups passed: portable project (25 production Swift syntax files, 54 shell scripts, plist/project and 8 SwiftPM tests), 14A, 13C, 13E, LiveSmoke, locked controller, 12A, 12B, 12C. New 14B test also passed. Old 13F all-130 results retained as historical evidence, not all rerun. Linux portable checks cannot type-check the actual iOS AVFoundation path or validate actual audio. No Xcode build, signing, live services, device test or GitHub upload.
