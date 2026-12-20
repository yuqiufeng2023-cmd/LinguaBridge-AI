# Build 110 · Consolidated 22 — Muse follow-up

Date: 2026-12-18 (Europe/Rome). Baseline: C21 complete source ZIP,
SHA-256 d1940f08e86e6c8984877a649c9dfbcf7674a1dd82204d9d39f1acb210f90a90.
No GitHub upload/dispatch, production compilation, signing, device or live API testing.

## Changes and remaining limits

- R-02: register lifecycle tickets in a condition-protected FIFO, wait for
  the turn without holding the admission mutex, then run on the original
  serial executor. Pending lifecycle work invalidates frames and blocks new
  reservations. This orders by registration, not by an unknowable external
  framework callback chronology. No asynchronous ownership of ReplayKit buffers;
  OCR and I/O still run on the serial executor. Added a held-frame/four-ticket
  ordering regression plus rejection/recovery assertions.
- NS-1: resolve the selected recognition languages against VisionKit's
  reported support, map simplified/traditional Chinese codes, deduplicate,
  and never instantiate the scanner on an empty result. Existing photo/album
  translation remains available; partially supported combinations retain the
  supported language(s). Seven portable model cases; Swift policy cases added.
  Actual support list, scanner recreation and UI require device validation.
- NS-2: a pure candidate mutation returns success only after configuration
  persistence succeeds. Save/delete check the original entry against current
  committed content to prevent stale writes. Failed save keeps editor and
  draft with an inline error, disables interactive dismissal after failure
  (explicit Cancel remains available); failed delete shows an error.
  Existing 300-item cap and validation retained. Test cases cover success,
  failed persistence, invalid drafts, stale edits/deletion, and full capacity.
  Actual SwiftUI persistence/UI behavior still requires Xcode/device testing.
- E-01: partial mitigation only. Stage configuration within the excluded
  session directory, set/check backup exclusion before atomic same-filesystem
  rename, then set/check exclusion at root destination before reporting arm success.
  Existing atomic writes and iOS completeFileProtection are preserved.
  Metadata failure attempts revocation and cleanup; filesystem failure can
  prevent cleanup. Real iOS exclusion/protection inheritance and failure
  paths remain unverified. OCR snapshots are still plaintext inside the
  App Group; no new keychain entitlement or signing permission was added.
- E-02: NOT fixed. Add explicit UI notice that the extension may continue
  after the host is closed, instructing user to stop broadcast in Control Center.
  Existing continuous authorization has a tested design expectation of up to
  24h of continuous renewals (not a device result), without fixed total
  duration. A mandatory foreground heartbeat could incorrectly kill valid
  background sessions; host-death enforcement requires a separately agreed
  authorization policy and real-device validation. Disclosure is not a fix.
- N-1 directory fsync unchanged: no unsupported EINVAL downgrade.

## Verification

Actual portable checks: 53 release-bundle, 37 dependency, 28 regression
runner, 9 SDK preflight tests (127/127, exit 0); static dependency/plan
matrix, 135 shell syntax checks, 12 Python syntax checks; extracted
source guards for region and scanner passed. Separate Python equivalence
models: 7 language cases, 100 forced FIFO inversion cases, 6 phrase cases;
Linux rename inode/content probe. Models are not compiled Swift and
Linux cannot prove iOS file protection or backup exclusion. New Swift
regressions are present but NOT run; swiftc and Xcode unavailable.
211 plan groups unchanged and NOT executed as a full suite here. No claim
that any of the 135 audit items has reached release closure. C20 IPA gates
and C21 reliability changes are retained without modification.

Next: validate Swift type checking, native tests and CI on macOS only on
approval; then unsigned real IPA gate, certificate group strings, re-sign
and device tests. Evaluate E-01 encryption with available signing privileges,
and E-02 privacy/continuity tradeoff before implementing a time limit.
