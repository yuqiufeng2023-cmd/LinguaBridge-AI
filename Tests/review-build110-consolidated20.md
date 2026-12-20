# Build 110 · Consolidated 20 — Muse C19 CI hardening

Date: 2026-12-18 (Europe/Rome). Baseline: original C19 archive, SHA-256
`706894ced18fa1c9dd2a279106bb4bba8cd0aa483e169fe5e18c60d60eb01c15`.
Scope: engineering scripts, tests, workflow, documentation only. No GitHub
upload/dispatch, real Xcode/Swift build, re-signing, device or real API test.

## Review disposition
- CI19-1 (P2): code-level repair of reported false greens. Candidate validation
  now requires the original validated device build directory at CLI entry.
  It checks exact regular-file inventory, sizes, SHA-256 and executable
  permission bits against that directory. The final candidate is checked
  before publishing the unsigned IPA filename. ZIP CRC failure is also logged.
- Independent structural checks: exact host/extension names and metadata,
  source-derived version and privacy manifests/notices, nonempty Assets.car,
  only BroadcastOCR.appex under PlugIns, executable owner bit and Unix mode,
  bounded Mach-O segment and section ranges and nonempty executable code,
  linked dylib references, bundled framework executables, platform and original
  isolation rules. CodeDirectory slot magic/minimum size and ad-hoc flags
  are checked; certificate/entitlement exclusion remains. Case/NFC aliases,
  file/parent conflicts and unsupported file types are rejected.
- No fixed VoiceActivityDetector.framework requirement: the project uses a
  SwiftPM library product; static linkage must remain valid. If dynamically
  linked, non-system load references must resolve to a device dylib in the
  package. The resolver handles loader/executable paths and local/main rpaths,
  permits direct system library paths and system Swift runtime rpaths.
- CI19-2: both entitlements dictionaries must match the reviewed minimum;
  reject project-wide signing, conditional signing overrides, unreviewed
  configuration files and identity/profile overrides. Original entitlements,
  pbxproj and simulator signing route unchanged.
- CI19-3: retain IPA validation and simulator architecture logs.
- CI19-5: dependency check and mutations also run before regression shards;
  keep existing macOS gates.
- CI19-6: recursive run-*.sh inventory compared with the unified plan and
  explicit 26-file legacy aggregate allowlist. Plan unchanged (211 groups,
  10 shards); new names require review.
- CI19-4: narrowly allow ordinary class attributes (e.g. @MainActor); exact
  suite and named floor remain. Regex parser is not a full Swift parser:
  new suite or declaration-like examples in source may still fail closed.

## Actual local evidence
C19 re-run: 105/105 Python gate tests. C20: 127/127 (53 release/IPA,
37 dependency, 28 runner, 9 SDK). All exit 0. Both dependency static and
plan matrix checks passed. C20: 135 shell syntax checks, 12 Python files
parsed, 20/20 separate CLI cross-version probes (17 old false greens became
rejections, one positive and two original security rejections preserved).
The packaging integration test uses fake Xcode/xcrun and skips real SDK/checkout
preflight, but executes actual bundle/IPA checkers and copy/ZIP/rename. A
synthetic valid package publishes its filename; deliberate resource removal
blocks it. These files are synthetic fixtures, not runnable applications.

## Limits and next gate
The IPA check proves structural checks + equality to the supplied original
device build tree. It is not a full Mach-O/dyld loader, cryptographic signature
verification, proof of compiler correctness, Apple eligibility or install
test. System library availability and actual framework layout are unresolved
until device artifacts are available. Thin ARM64, nonempty Assets.car,
device minimum OS, code/section/metadata format and Swift runtime references
must be checked against a real Xcode-produced IPA; a new toolchain can trigger
a conservative false rejection. Do not waive this gate to force green.
Swift/Xcode not available in this local execution. No new native evidence:
211-group Swift regression, 11 hosted XCTest/Keychain, real unsigned IPA,
TSan, signer App Group compatibility and re-sign/install/device/API testing
remain open. No change to E-01/E-02, N-1 or audio/region behavioral residuals.
Original 135-item tracker unchanged; no release-level closure is claimed.
