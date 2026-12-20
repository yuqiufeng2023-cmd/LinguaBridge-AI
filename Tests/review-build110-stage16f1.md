# Build110 Stage16F-1 — bounded media import

Baseline: Stage16E7C ZIP, 805 files, all retained. User explicitly deferred remaining ScreenCaptureKit work until the final repair rounds.

## Production changes
- `MediaSubtitle.swift`: replace `copyItem` with 1 MiB bounded `FileHandle` reads and writes into the existing private per-import directory; validate regular source and reject substituted symlinks at open; enforce 64 GiB (not GB) batch copy cap before reading, at least 512 MiB local free-space reserve, recheck every 64 MiB and after copy; compare source size and metadata before publication. Source mutation detection is best effort, not a content integrity hash. Cancel or fail before publishing, attempt removal of partial copy. Existing protection and lease lifetime retained.
- `MediaTranslationView.swift`: carry explicit synchronized cancellation across Files coordinator callback, preserve security-scoped access and detached worker; Photos uses the same bounded copier, its cancellation depends on provider task propagation. Existing global worker gate, old selection and post-copy AVAsset validation unchanged. UI describes cap and direct playback alternative. No modification to LiveVideoAudio / RegionLiveVideo direct external URL playback; their limits are independent.
- Main app privacy manifest declares DiskSpace reason E174.1. Storage values are not transmitted. The remainder of the privacy audit is still open.
- New smoke test wired into Linux smoke and existing CI shard; no new dependencies.

## Verification actually run
- Previous manifest: 804 entries checked. All 805 original ZIP files present.
- 87 production Swift assertions using temporary-file I/O and injected capacity/cancellation: policy boundaries, byte equality, cancel at each checkpoint, low capacity at preflight/periodic/final checks, substituted symlink, source truncation/growth, lease lifetime/cleanup. Includes real 64 MiB streamed write; no actual disk exhaustion simulated by filling disk.
- 8 source integration checks (not iOS runtime).
- 7 prior production media suites passed: Stage3/4/5/7A/7B/7C/7D. Includes 32 unique leases, recognition review, 484 render sizes, 12h policy windows and 24h transcript/timeline policy. These are portable logic tests, not media playback benchmarks.
- Python build policy: dependency 16, SDK preflight 9, release bundle 20 (45 total), all passed. All 26 production Swift files parsed; production MediaSubtitle compiled for Linux.

## Remaining / decisions
B-02 partly addressed: 64 GiB limit and 512 MiB reserve selected as conservative defaults, not user-specified limits. Existing duration/track/export validation still after private copy, rather than doing potentially blocking AVAsset probing inside NSFileCoordinator. Single blocking system read/write, coordination or cloud/Photos download may not interrupt promptly; no guarantee of immediate cancellation. Device free-space estimate is not a reservation. No real iOS filesystem, USB, Photos, media decoding, native Xcode build, signing or GitHub upload. Direct external playback unchanged; separately test USB disconnect, stale scopes and real playback. Source mutation checks are best effort; partial copy cleanup itself can fail if storage becomes inaccessible. No actual background work. Next: Stage16F-2 camera/image permissions and bounded image import; native ScreenCaptureKit backlog remains for final repair.

## References
- https://developer.apple.com/documentation/foundation/filehandle/read(uptocount:)
- https://developer.apple.com/documentation/foundation/improving-performance-and-stability-when-accessing-the-file-system
- https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype
