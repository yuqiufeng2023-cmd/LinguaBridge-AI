# Stage 16C-2 — credential compensation and history bounds

Baseline: Stage16C1. All prior archive paths preserved. No new dependency.

## Production changes
- `ConfigurationSnapshot.commit`: when configuration changes, atomically persist it before a requested credential change; a write failure never invokes Keychain. If Keychain reports failure, restore previous snapshot; if compensation fails, publish last successful disk snapshot and explicitly report inconsistency. If configuration unchanged, only perform credential change. Keychain and filesystem cannot be one atomic transaction; process termination between them is not covered. Existing credential scope prevents cross-endpoint reuse. No automatic orphan credential deletion.
- `Store` and `ProviderEditor`: use commit for add/edit/delete; favorites removal is in the same snapshot. Do not dismiss or report success after failure. Editor no longer preloads saved plaintext into view State; unchanged endpoint and empty input preserve the key and network test retrieves it only when needed; incompatible simultaneous clear/new input is rejected. Keychain status distinguished in editor, duplicate add retries update; other callers still use legacy empty-string accessor. Native Security code is not executed on Linux.
- `HistoryTools`: bounded 16 MiB read/write, up to 5,000 legacy entries read, unique IDs, finite dates, 2 MiB per original/translation and 4 KiB metadata field checks. New writes limited to 1,000 records and 500 starred records; pre-existing over-limit counts may remain or decrease, not grow. Existing ordinary retention remains 500; no automatic deletion of legacy stars. A byte-limit failure rejects the write and preserves old history. Legacy defaults validated before migration. Settings clarifies disabling history does not delete old records and reports deletion outcome. History screen describes limits. No background I/O migration or explicit damaged-file recovery UI yet.

## Verification
- Stage16C2 36 assertions: actual Foundation files, injected credential/write/rollback failures, ordering, unchanged snapshot, history limits, legacy migration and preservation of invalid/oversized files. Credential closure is a substitute, not actual iOS Keychain.
- Stage16C1 16 assertions, BackupSmoke 18 assertion groups, HistorySmoke 12 cases, UsageSmoke 8 cases and persistence tests passed. 25/25 production Swift files parsed; four Python build-policy suites passed. No SwiftUI typecheck, Xcode build, true Keychain, real vendor calls or device tests. CI/local smoke configured, not run on GitHub.
- References: https://developer.apple.com/documentation/security/updating-and-deleting-keychain-items ; https://developer.apple.com/documentation/security/errsecduplicateitem ; https://developer.apple.com/documentation/foundation/nsdata/writingoptions/atomic

## Remaining
Stage16C3: configuration field validation and recovery UX, backup truncation/secret exposure, privacy and outstanding Keychain behavior. Consider cross-store crash journal only with careful secret isolation; do not claim atomic filesystem+Keychain. No upload or IPA.
