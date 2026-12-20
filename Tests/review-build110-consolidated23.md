# Build 110 · Consolidated 23 — Muse reliability follow-up

2026-12-18 (Europe/Rome). C22 source ZIP SHA-256:
1eedced27b2c221af4e9d23c315a2997387204fe37a697d0604a99892d48c603.
No GitHub upload/dispatch, production compilation, signing, device or live API testing.

## Changes and limits

- NS-4 / HistoryTools: reserve total capacity using min(5000, max(1000,
  previous count)), preserve every existing starred record, retain at most 500 ordinary
  entries and reduce ordinary allowance when legacy favorites occupy more room.
  If not every new unique entry fits, reject the whole mutation before persistence.
  Stable-ID retry preserves existing contents and stars. Existing field, count, byte,
  disk conflict and atomic write validation unchanged. Normal oldest ordinary
  pruning remains policy. A 5000-favorite library cannot accept a new ordinary entry;
  explicit error requests export/cleanup rather than deleting favorites.
  Media updates preserve existing entries rather than trimming the very entry
  being updated. Added 5000-entry legacy, full-favorite, atomic batch and retry cases.
- NEW-L3: the C22 root alert was already wired to historyFailureID. C23 stores a
  separate latest-failure message that a later successful commit cannot erase
  before SwiftUI observes the event. History view retains a session-local notice.
  Queue remains bounded at 32; rejected single entries are not automatically
  persisted, retried or given a durable recovery spool. Multiple simultaneous
  alerts can coalesce; latest failure is kept. Partial mitigation, not guaranteed
  lossless history or formal closure.
- U-08 / NEW-L2: keep exact UTF-8 bytes for ordinary IDs up to 128 KiB;
  for larger IDs within the existing 4 MiB input budget, use domain-separated
  SHA-256 on CryptoKit hosts. Digest key cost is 32 bytes, preserving prior FIFO
  memory budgeting and avoiding full-cache flush by one long ID. No transcript
  matching; missing, non-string, over-budget IDs and Gemini events without
  explicit IDs retain prior pass-through behavior. On hosts without CryptoKit
  oversized literal identity passes through instead of flushing cache; the
  CryptoKit path is not a test result. Added explicit long-ID, boundary, ordinary
  cache retention, and existing FIFO oracle regressions. Real provider behavior
  and SHA-256 path need native execution; hash collision risk is not zero.
- U-14: continuous facing-dialogue cloud translation now uses the existing
  locked-live complete-pair policy with up to two adjacent pairs (600 characters
  and 2048 UTF-8 bytes per field; 4096 total bytes). Context is scoped to the
  route, continuous session, speech direction, ASR final uptime and 30-second
  gap. Topic switch, invalid/oversized pair, quality-warning or route/session
  change prevent inappropriate reuse. Existing prompt data boundaries are
  reused via spokenSegment; manual text, offline and Google Basic paths retain
  their respective behavior. Existing semantic warning is heuristic, not
  independent validation of meaning. Multipart spoken rules unchanged: only
  initial chunk gets prior session reference. Bounded complete-pair behavior
  deliberately drops an overlong pair instead of clipping it; real-model
  quality is unverified.
- NS-3 / U-05: bounded file read, encrypted-format check, plain decoding and
  Keychain inventory moved to utility detached task, and encrypted decoding
  follows KDF in same worker. Security scope spans read, released by defer.
  Main actor updates only current import generation; leaving page invalidates
  generation, but in-flight bounded work can complete. Configuration merge
  still revalidates secrets and persists on the original path. Export and other
  synchronous configuration operations untouched; global transaction lock can
  still contend with main actor; no device latency claim. No new permissions.
- E-01/E-02 and N-1 unchanged from C22; no signature or production CI gate weakening.

## Evidence

127/127 Python engineering tests (53 release, 37 dependency, 28 regression
runner, 9 SDK) exit 0; dependency static check, regression matrix, 135 shell
syntax and 12 Python syntax checks exit 0. Extracted source guards of five
existing runners pass, including old and new integration checks. Independent
Python model probes: 3000 randomized history capacity cases, explicit full
legacy/atomic batch negatives, SHA-256 domain separation and bounds, complete
pair byte budget. These do not execute Swift. Source regressions added to
HistorySmoke and ConsolidatedLiveReliabilitySmoke; Swift/Xcode unavailable,
no native test or 211-group full regression claimed. Unchanged CI scripts,
workflow, project, signing and regression plan verified by per-file digest.

Formal release remains blocked on Xcode, 11 hosted XCTest, all 211 groups,
real unsigned IPA, signing with actual App Group authorization, device and
API tests. Prior C22 remaining privacy/host-liveness issues remain open.
