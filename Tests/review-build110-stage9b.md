# LinguaBridge AI v0.9.11 Build 110 — Stage 9B

Baseline: exact Stage 9A REVIEW archive. No version, deployment target, permissions, player, provider or GitHub changes.

## Production changes
- `RegionCaptureChannel.swift`: shared JSON reads use an opened nonblocking, close-on-exec, no-follow descriptor; require regular file, 1–32768 bytes, bounded read loop and matching initial size. Reject FIFOs, directories, symlink leaves, empty/oversize/malformed files instead of blocking or following a symlink. This is defensive corruption handling, not a sandbox against an adversary controlling the entire App Group directory.
- Single serial broadcast writer checks previous publication before atomic replacement. Identical repeat is idempotent; same-time conflict, backwards timestamp, corrupted predecessor or update after `.stopped` throws rather than overwriting. Revalidate configuration before writing. Native SampleHandler already ends the broadcast on publication error. Old mailbox may remain readable within its existing 4-second freshness window; foreground lifecycle watchdog and rearm still required after an error. This is not a multi-writer atomic compare-and-swap; existing exclusive claim and serial writer assumptions remain.
- No extra frames, transcripts, API credentials, or output fingerprints written to disk. The added predecessor read costs one bounded local file read per distinct publication attempt; real-device performance remains unmeasured. Equal timestamps for different lifecycle events conservatively terminate the broadcast. Cross-process fingerprint transport and continuous actual OCR/PiP integration remain unimplemented; do not enable concurrent real capture based on this change.

## Verification
New Stage 9B actual production portable test: 2,000 atomic replacements, 2,000 identical repeats, 4,000 conflicting/late attempts, sticky termination, malformed/oversize/empty/FIFO/directory/symlink rejection and generation isolation. Passed. Prior Stage 6C, 6E, 8B, 8K, 8Z targeted tests passed. Additional optimized Stage 8A command reached tool timeout; no new result claimed. All 25 production Swift files passed parser; six shell scripts parsed; six project/plist/entitlement/privacy files linted. Full historic suite not run. No native Apple SDK type-check, Xcode build/signing, iPhone tests, GitHub push, or actual API calls. iOS 18–27 remains a compatibility goal, not a verified result.

## Next
Prioritize a session-scoped, bounded overlay feedback channel with explicit renderer ownership and revocation; keep fingerprint disclosure minimal and verify actual screen feedback on device before enabling live coexistence. No additional third-party code copied or new dependency introduced in this stage.
