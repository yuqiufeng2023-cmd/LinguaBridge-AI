# Consolidated 28 — shared configuration secret scan

Scope: C27 exact local source baseline. No GitHub upload, production build,
Xcode, CI dispatch, re-signing, device or external API calls. Build 110 retained.

## Code changes
- Backup and standalone glossary import/export now share ConfigurationSecretScanner.
  The original backup field inventory, exact nonempty known-key matching and
  narrow token patterns are retained. The scanner inspects raw strings and one
  percent-decoded layer, decoding valid %HH escapes independently of malformed
  neighboring escapes. Invalid UTF-8 is replaced for the decoded scan only; raw
  input is also inspected. The original file is not modified or normalized.
  No discovered key is interpolated into a scanner error.
- Standalone glossary preliminary read, format validation, Keychain inventory
  and scan now execute in the existing utility worker. Provider snapshots and
  credential revision are compared on the main actor before showing preview.
  Existing single-worker slot, read bounds, scoped access and cancellation
  guards remain. Confirmation and export still use a fresh synchronous inventory
  and common scanner; failure leaves the existing glossary unchanged.
- Production changes are restricted to Backup.swift and Settings.swift.
  No changes to settings features, backup encryption, entitlements, deployment
  target, project, CI workflow or 211-group regression plan.

## Verification
- 127/127 Python engineering tests (release bundle 53, build dependencies 37,
  regression runner 28, SDK preflight 9), dependency and plan checks, 135 shell
  scripts, 12 Python syntax checks, 7 extracted source integration guards.
- 11/11 new negative source mutations rejected, plus 9/9 C26 backup and 9/9 C27
  realtime/region negative source mutations rejected. These are source guards,
  not Swift behavior tests. Initial new mutation harness only accepted
  AssertionError; missing-substring rejection also raises ValueError. Corrected
  harness to accept that explicit failure mode and reran all 11 successfully.
- Independent Python model: 7 secret positives, 7 ordinary negatives,
  5,000 seeded comparisons of tolerant percent decoding against urllib.
  This does not execute Swift.
- Existing Stage16I3 Swift smoke expanded with 7 rejected glossary/backup
  cases and 4 accepted ordinary cases using real production scanner; not run
  because swiftc/Xcode unavailable.
- No claims of native compilation or full 211/11 gate passing.

## Remaining limits / risk
- Only one percent-decoding layer, exact known keys and narrow heuristic
  patterns; it cannot detect every arbitrary secret, nested encoding,
  transformed key or direct manual glossary input. Recognizable tokens in
  intentionally literal examples may be rejected by the stricter policy.
- Confirm/export inventory remains synchronous; preliminary reads are off-main
  only. External Keychain changes outside the store revision are still checked
  on final confirmation; there is no atomic cross-process transaction tying
  preview and confirmation to external writers.
- Existing App Group authorization, unsigned IPA real product, device fsync,
  memory/lifecycle and real API validation remain open. No original 135-row
  audit re-adjudication; closure-level remains 0/135 under Muse's full gate.
