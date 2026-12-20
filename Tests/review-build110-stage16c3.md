# Stage 16C-3 — backup privacy, merge limits and local snapshot validation

Baseline: Stage16C2 full archive. No feature removal, new dependency, GitHub upload, Xcode or device run.

## Changes
- Canonical configuration snapshots validate provider count, unique IDs, endpoint, field limits, sampling ranges, favorite owner and uniqueness, and phrase limits on load and save; failed validation preserves existing files. Legacy migration can still write legacy files before canonical validation; original content retained. Added settings buttons to retry unreadable configuration/history without overwriting corrupt input or deleting data. Permanent corruption recovery/export/reset is not implemented.
- Backup export checks known current provider Keychain secrets transiently and common token patterns in decoded string fields, including percent-decoded URL values. Unavailable or invalid Keychain lookup blocks export; no keys serialized. Import checks common token patterns before preview. This is heuristic, not a proof of secret absence; arbitrary/unknown/orphan keys, transformed representations and other sensitive user content may not be detected. JSON remains unencrypted, explicit warning. No new cryptography. 
- Favorite overflow rejects merge rather than silently truncating. Phrase merge returns added/duplicate/omitted counts; UI refuses whole merge if any omission, otherwise reports counts. Existing compatibility helper remains. Unknown backup version explicitly rejected; language fields bounded. No automatic migration to future format or unknown nested field round-trip.
- Settings discloses system backup may include local data. No automatic backup exclusion or deletion. User preferences remain outside atomic configuration snapshot.

## Checks actually run
- Stage16C3 28 assertions: actual production Foundation code and file I/O, JSON field allowlist, sentinel keys in multiple fields, percent-encoded key, common secret patterns, merge capacity, invalid canonical file preservation. Keychain input simulated, not actual iOS Security API.
- Stage16C1 16, Stage16C2 36, BackupSmoke 18 groups, 55 Python build-policy tests passed. All 25 production Swift files parsed; final BackupView parse and Stage16C3 repeated after small edits. No full historical regression, no SwiftUI typecheck, no Xcode build, no real Keychain, no device tests.
- References: https://developer.apple.com/documentation/foundation/jsondecoder ; https://developer.apple.com/documentation/foundation/nsdata/writingoptions/atomic ; https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup

## Remaining
Non-destructive permanent corruption recovery, optional encrypted export and integrity, credential orphan handling, device backup privacy choices, and asynchronous persistence are open in the 135-item tracker. Move next to Stage16D audio core P1 fixes; remaining data items must be revisited before delivery.
