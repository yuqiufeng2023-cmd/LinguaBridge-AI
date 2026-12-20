# Stage 14F-2 — Supplemental regression and release security review

Baseline: Stage 14F full archive, 671 files; its 670 manifest entries checked before editing. All 25 production Swift files and original 135 regression commands are unchanged. Version 0.9.11 (110), iOS deployment target 18.0, no new dependencies, no cloud build or upload.

## Changes
- `.github/workflows/build-ios.yml`: fixed checkout v4.4.0 to `11d5960a326750d5838078e36cf38b85af677262` and upload-artifact v4.6.2 to `ea165f8d65b6e75b540449e92b4886f43607fa02` using the upstream release commit links. Keep manual dispatch, contents: read, non-persisted checkout credentials and all five regression shards as build prerequisites. Artifact names now include run attempt to keep reruns separate. Add runner fixture gate before Xcode. These remain v4 versions, not a claim that they are the latest or free of vulnerabilities; hosted runner compatibility and future runtime updates require review.
- `Tests/run-stage13f-regression.py`: validate plan/group names, reject empty selections and nonempty output directories, claim new output directory exclusively, save plan SHA-256 and selected group IDs, write per-group JSON atomically, write final summary with explicit success/failure. A process killed mid-run cannot produce a complete summary. Existing test commands/timeouts unchanged. Always use new output directories.
- `Scripts/build-ios.sh`: refuse any previous content (including hidden/partial Payload or derived data) and claim a fresh empty directory exclusively before invoking Xcode. Old contents remain untouched. No real Xcode invocation tested.
- `Tests/test-regression-runner.py`: 10 fixtures for runner selection, stale outputs, invalid names, failure status, workflow pins/gates, partial build-directory rejection. Existing 20 bundle fixtures passed again. YAML parse and portable project tests passed.

## Focused security review (source only)
- KeyStore: scoped atomic Keychain credential, `WhenUnlockedThisDeviceOnly`; changed endpoint/authentication mode does not silently reuse credentials. Cloud HTTPS, local HTTP explicitly no API key, credentials disallow controls, ephemeral URLSession, no redirects, no raw server error bodies. No general claim of zero leakage or complete penetration test.
- Provider backup exports no stored Keychain key; imported new endpoints get fresh IDs; export is plaintext and optional phrases may contain personal data. User-supplied names, paths and custom prompts must not contain secrets. History uses complete file protection in iOS `LocalJSONStorage`.
- App Group OCR mailbox uses bounded, atomic reads/writes and session cleanup. Actual iOS data protection class, lock behavior, shared-container access, stale session cleanup and privacy of external OCR/cloud data require device verification. Do not claim certification or change capture policy in this patch.
- App and extension retain iOS 18 deployment target; inspect guarded iOS 26 APIs and dependency integration. Linux parse does not validate SDK availability or iOS 18/27 device behavior. Info.plist, entitlements and privacy manifests are unchanged from 14F.
- Existing VoiceActivityDetector pinned revision `af2a72a72542a18d88668e74063c08bfffad53cf`; public Package.swift declares iOS 15, Swift tools 5.7, static Swift/C targets with no external package dependencies declared. Public README describes local VAD and MIT licensing. Exact upstream license files were not retrieved; bundled notices retained. Must check resolved source/license and Xcode package build before distribution.

## Verification
135/135 planned regression groups now have successful execution evidence: 18 previously confirmed in 14F and 117 newly completed in this supplement; no final failures or missing groups. Both snapshots share the same 25 production Swift files and the historical test commands. Supplement batch used original 14F runner loaded before editing; new runner verified separately with fixtures. The 12A independent repeat was interrupted, not counted; batch 12A passed all 20,000 operations with confirmed exit result. 9K also passed. Full portable project test rerun passed (25 Swift parses, 57 shell syntax checks, 93 unique Xcode objects, both app/extension plists and manifests, iOS 18 deployment target, 8 SwiftPM tests). 10 new fixtures and 20 existing bundle fixtures passed. The two regression evidence archives are separate; summary is combined coverage, not a single new 135-group run on the final CI configuration.

No Xcode build, Apple SDK typechecking, real iOS device testing, dependency compilation, signed IPA, real API connection or GitHub upload. Current stage portable gate complete; actual Xcode and on-device gates remain open.

References:
- https://mas.owasp.org/MASVS/
- https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly
- https://docs.github.com/en/actions/reference/security/secure-use
- https://github.com/actions/checkout/releases/tag/v4.4.0
- https://github.com/actions/upload-artifact/releases/tag/v4.6.2
- https://raw.githubusercontent.com/usespeakeasy/VoiceActivityDetector/af2a72a72542a18d88668e74063c08bfffad53cf/Package.swift
