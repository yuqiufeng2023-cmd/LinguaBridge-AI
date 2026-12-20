# Stage 14F-2 — Acceptance gates

- [x] All 135 portable regression groups have successful evidence (18 from 14F, 117 supplement; same production Swift). 12A and 9K confirmed; original and new logs preserved separately.
- [x] Fresh-output, artifact isolation and fixed action revision fixtures (10) plus bundle validation fixtures (20), portable project test including SwiftPM (8).
- [ ] Authorize GitHub upload and verify actual hosted workflow, all five fresh shards, pinned action runtime compatibility, artifact names per attempt, no stale outputs.
- [ ] Build simulator and iPhone with actual Xcode/iOS SDK; resolve and inspect VAD package and license, review privacy reports and deployment availability for iOS 18/27.
- [ ] Inspect App Group signed entitlements/provisioning, actual file protection/locked device access, screenshot/OCR revocation and cleanup; confirm cloud speech/text consent and backup warnings.
- [ ] Sign and install for testing; run on-device functional, audio, video, translation, memory/energy and network acceptance (see prior device checklists).
- [ ] Review remaining release/security issues before distribution. Portable regression success is not a signed build or runtime security certification.
