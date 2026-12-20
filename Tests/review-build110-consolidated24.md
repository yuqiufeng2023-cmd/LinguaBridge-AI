# Build 110 · Consolidated 24 — Muse follow-up

Baseline C23 complete source ZIP SHA-256:
ad95cdcab0235922071ba5f356faf4a2cc052999fbf3e1eb465f29b58fe30c26.
No GitHub upload/dispatch, production compilation, signing, device or live API testing.

## Code changes and limits

- U-21 / R-04: screen OCR retains the last nonempty original through new
  attempts, empty recognition, crop changes and failed loads. Separate full
  screenshot/shortcut and region slots prevent mixing modes. Display explicitly
  labels the most recent original as possibly different from the current image
  or region; copying/sharing and explicit clearing remain accessible. Images
  still clear on new loads as before; no extra previous-image retention.
  Stale/cancelled operation guards remain; the post-OCR key check still precedes
  any cloud translation, with local OCR retained on a current-route key failure.
  Facing-dialogue photo OCR preserves previous panels until new recognition
  and has a separate local, transient, copyable/clearable last-original view.
  No new persistence, upload, or cross-session archive. The latest valid
  original replaces the preceding one. Actual SwiftUI and device behavior
  pending.
- U-26: additive optional glossary in v1 configuration backups. Explicit
  opt-in export and separate default-off replace toggle on restore, preview
  and warning for empty replacement. Old backups omit the field and do not
  modify local glossary. Validation uses existing UTF-8 interchange
  (64 KiB, 4000 characters, 40 groups; explicit empty allowed); known/residual
  key and secret-pattern scanning includes the glossary and percent-decoded
  text. A stale glossary preview blocks configuration merge on selected restore.
  Apply the glossary only after configuration commit. As elsewhere, preference
  writing uses UserDefaults, not a cross-store atomic transaction; previous
  versions can ignore the new optional field. Conflicts follow existing
  glossary import policy and are not silently resolved.
- U-16 partial: batch writes into SSE decoder per line or <=4096 bytes while
  retaining immediate LF flush, CRLF/UTF-8 handling, original line/event/total
  caps, cancellation and terminal checks. Existing one-byte decoder preserved
  for comparison. URLSession.AsyncBytes still yields bytes; no claim of
  transport-level chunk I/O or measured speedup. Non-2xx reader unchanged.
- U-18 partial: cache compiled escaped term patterns using a lock and bounded
  128 entries, no retained pattern over 4096 UTF-8 bytes; Han regex compiled
  once. ICU matching expression unchanged; no force unwrap. No global
  redesign of regex or all error paths. Matching after cache reset and
  boundaries have Swift regression cases; actual ICU execution pending.
- U-12 / U-27 partial: credential lookup now distinguishes pending/unreadable
  intent, invalid endpoint/item, scope mismatch and numeric OSStatus.
  Editor and requireAvailableKey receive fixed messages, with credential
  diagnostic category. Nil/absent/key behavior and fail-closed authorization
  unchanged; backup preflight does not repeat lookup unnecessarily. SSE
  decoder errors use invalidResponse, network transport errors get safe
  network categories without changing retry classification. Other callers
  still show generic errors; no telemetry, no new signing permission,
  no actual Keychain verification. E-01/E-02/N-1 unchanged.

## Verification

Actual portable checks: 53 release-bundle, 37 dependency, 28 regression runner,
9 SDK preflight tests (127/127 exit 0); dependency static and plan matrix
exit 0; 135 shell syntax checks, 12 Python syntax checks; extracted
source guards from six existing smoke runners passed. Independent Python
models: 1200 random SSE differential streams (byte vs staged), 5 negative
boundaries and exact line limit, 24 glossary optional/empty/selected/stale
combinations, independent OCR retention cases. These are models, not
Swift execution. Swift positive/negative cases in existing planned
ConsolidatedClosureSmoke and Build110Stage16I3Smoke. No new plan groups;
211 groups and 11 native XCTest NOT executed. swiftc and Xcode unavailable.
No formal release closure claimed.

Next: controlled Mac/Xcode verification with exact-source logs before any
production publication; real unsigned IPA validation, certificate App Group
matching, re-sign and device/API tests. E-01 plaintext snapshots and E-02
host-death liveness policy remain open, N-1 fsync behavior requires device.
