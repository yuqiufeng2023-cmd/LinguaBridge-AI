# Stage 16I-3 — independent backup import and usage metadata safety

Baseline: Stage16I2A review ZIP. Verified all 920 baseline manifest entries. User instructed that the known outstanding issues from Stage16I1 should be revisited after the final three-AI cross-review; these issues remain open and are deliberately not changed here.

## Production changes
- `BackupView.swift`: external backup importer now reuses the established `OCRPhotoImport.read` regular-file, no-follow, nonblocking-open, bounded chunk reader with the existing 2,000,000-byte backup limit, before JSON decoding. Explicit messages for oversized or changed-size input; reject empty, nonregular and symbolic-link input. Security-scoped access remains. The reader detects size changes, not all same-size concurrent content changes; iOS file-provider materialization and access are untested. No change to merge, Keychain, backup format, or damaged configuration recovery.
- `API.swift`: usage metadata excludes JSON Boolean values (Core Foundation type ID), malformed preferred aliases, nonintegral/negative/nonfinite/out-of-range counts and invalid Gemini thought counts; total output must stay within the existing per-count maximum of 10^12. Unknown counts remain nil rather than invented; JSON number precision is limited to Foundation's parsed representation. Validate stored/recorded token count bounds before displaying aggregate totals or estimating fees. Usage ledger now uses the existing 16 MiB storage read/write/migration budget. Retains the 2,000 receipt policy, explicit clear, failed-write behavior, and unmodified invalid on-disk files until explicit user action. This is not a crash-safe transaction or comprehensive corrupted-data recovery.

## Verification this turn
- 69 direct assertions for real file input, JSON metadata and ledger behavior, 4 source wiring checks. Real FIFO/symlink/directory rejection; no vendor calls.
- Eight targeted historical groups passed: UsageSmoke, APISmoke, 16C1 (16), 16C2 (36), 16C3 (28), 16F2 (123), 16I2A (82), 16H2 (325). See `Tests/stage16i3-evidence/`.
- Four Python suites passed (17 runner, 31 release, 22 dependency, 9 SDK = 79). All 26 production Swift files parsed. Direct API and bounded-reader compilation in Swift smoke; native BackupView typechecking/behavior not tested.
- Unified regression plan 176 groups (8 shards of 22); not all executed. No Xcode native compilation, actual API calls, GitHub upload, IPA, or device testing.

## Deferred unchanged
Gemini session resumption, OpenAI session config echo and language allowlist, network switching and recording continuity (including 12-second handoff), configuration/Keychain crash consistency, original-data isolation/recovery, native OCR/Speech/PiP blocking, ScreenCaptureKit real SDK/background/overlay verification. Keep all 135 original audit IDs; this round is limited to independent file/usage safety. Next stage 16I-4 full regression and source review, then three-AI cross-review and targeted repair per user instruction.

References: https://developer.apple.com/documentation/foundation/filehandle/read(uptocount:); https://developer.apple.com/documentation/corefoundation/cfgettypeid(_:); https://developer.apple.com/documentation/corefoundation/cfbooleangettypeid()
