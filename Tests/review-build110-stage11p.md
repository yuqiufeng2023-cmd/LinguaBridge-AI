# Build 110 Stage 11P source review

Baseline: Stage 11O full archive, all 476 manifest hashes verified against original ZIP before changes were finalized. Production edits: RegionCaptureView.swift, RegionCaptureChannel.swift only.

## Implementation
- Foreground continuous region subtitle diagnostics now enforce a per-worker monotonic 15-second deadline, covering Apple pack status checks and translation, or cloud requests and multipart permission checks. Existing 300 ms foreground poll checks expiry, as do the worker entry, native preflight return, translation return, immediately before publication and error handling. A timeout invalidates the authorized translation generation, resets caption and relay, revokes feedback, cancels the task and prompts explicit re-enable. No automatic retry or engine switching. The 15-second budget is a new conservative design choice, not a measured provider SLA. It may stop slow but valid requests.
- Cancellation remains cooperative. The view does not clear the task or release the child media slot merely because time expired; defer releases the child on Swift worker exit, and the existing Apple native call gate retains its independent slot until the native operation returns. Tokens are generation/worker-bound and old cleanup cannot clear a different deadline. Cancelled cloud requests already sent may still be processed/billed. If the main actor is blocked or the app suspended, UI timeout handling can be delayed; late success still cannot publish after its checked deadline. No claim of hard OS-level termination.
- Existing dynamic PiP 10-second deadline, one-shot return flow, OCR, translation providers, authorization and 120-character dynamic caption cap unchanged. No added total playback/broadcast duration limit, new dependencies or automatic fallback.

## References
- https://developer.apple.com/documentation/swift/task/cancel()
- https://developer.apple.com/documentation/swift/continuousclock
- https://github.com/apple/swift-async-algorithms (clock-based timing patterns)
Independent implementation; no third-party source copied.

## Verification
Portable Swift policy checks, regression executable output and production syntax parsing only; the foreground SwiftUI integration and Apple/cloud cancellation require iOS SDK build and real device tests. See test log and checklist. No Xcode build, API call, device test or GitHub upload.
