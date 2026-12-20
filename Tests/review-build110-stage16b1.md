# Build 110 Stage 16A + 16B-1 — independent audit reconciliation and first API safety fixes

Date: 2026-12-17. Baseline: original Stage15C archive; 697 files, all 696 entries in its checksum manifest verified. 25 production Swift files retained. No dependency changes, no GitHub upload, no Xcode build, no real API calls or device testing. New source changes limited to API.swift and Settings.swift, plus portable tests/CI wiring and documentation.

## Reconciliation

See `stage16-audit-tracker.md` for all 135 original report entries (Muse 121, Gemini 8, Dola 6), preserving duplicates. This is initial triage, not a fully verified audit or a unique bug count. G-01/G-02/G-03: current official OpenAI and DeepSeek docs contradict the obsolete-protocol objections. Keep gpt-live-transcribe/languages/keywords/manual commit and dedicated realtime translation socket; actual handshake echo is still unverified. Keep DeepSeek retirement migration and explicit non-thinking mode; optional thinking is a product choice, not a confirmed protocol bug. O-01: the reported split-secret bypass does not reproduce because accumulation is cumulative and previews withhold partial secret suffixes; tested every split position of a 13-character sentinel. O-03: confirmed prior utterance context already exists in LiveController; within-turn fragment behavior needs separate quality testing. B-04: ReplayKit documents serial callback invocation, but synchronous OCR may still be expensive. A-01/A-02: team and entitlements require actual signing; blank Team does not block unsigned compile, intentionally separate personal sideload from distribution. A-04: confirmed missing source manifest and relevant iOS 27 requirement, verify generated Info.plist and actual launch later.

## Implemented in 16B-1

- O-02/B-11: bounded post-decode iterative JSON scan: max nesting 128, max scheduled keys+values/nodes 100,000, check even with no credential. Reject limit breaches distinctly from key echo, with pause/no replay. Existing body limits remain; Foundation JSON deserialization occurs before this scan and is not independently benchmarked on Apple SDK.
- G-04: confirmed false positive when a very short token collides with protocol keys. Preserve exact credential substring scanning, no bypass or relaxed redaction. Conservative compatibility tradeoff: local authenticated HTTPS token must have >=8 characters, with explicit request preflight and settings message; no-key local mode remains supported. Users with existing shorter tokens must rotate them at the server. No claim that every short token is supported or every false positive eliminated. Cloud/custom non-local mode unchanged.
- D-01: Claude sampling parameters stripped for known new and unknown model IDs; legacy identifiable Claude versions retain explicit temperature under the existing API version. UI disables unsupported temperature; previously stored optional values are preserved rather than silently erased. Actual vendor request still needs real key verification.
- D-06: Google official endpoint only, exact documented gemini-4-argon (including models/ prefix) migrates to gemini-4-carbon via existing migration notification, stored provider/favorites normalization, request route and effective low-thinking parameters. Unknown suffixes and third-party endpoints not silently migrated. Billing/model notice preserved; actual availability varies by account. Store persistence failure is a separate stage 16C task.
- B-11 partial: cumulative model-list limit 10,000 IDs, 1 MiB UTF-8 bytes, 1,024 bytes per ID, fail closed with manual entry guidance. SSE algorithmic performance remains pending.
- Add 66 assertion tests compiled with full production API.swift; mock HTTP checks official Carbon request path, not real provider or Apple platform. New CI and local smoke entry invokes these independently from unchanged 135-command historical plan. Existing APISmoke fixture changed from unknown 'm' to identifiable legacy Claude model to preserve the intended temperature-supported test; new tests assert unknown/new model omission.

## Validation performed

- 66/66 new portable assertions; 4 existing regression groups independently rerun (APISmoke, Feature103Smoke, Stage14D 35 mock HTTP cases, stream transport fixture).
- 55/55 Python build-policy and SDK mock/static checks (16+9+10+20). Swift parse for all 25 production Swift files. Linux Swift 6.2.1 using Swift 5 language mode; no iOS SDK typechecking, native Apple URLSession.bytes, Keychain, UI or AVFoundation verification.
- Existing 135 historical regression commands preserved; not all rerun this round. Existing user data and real API keys not accessed. Do not equate any test totals with full product acceptance.

## Official sources checked

- https://developers.openai.com/api/docs/guides/realtime-transcription
- https://developers.openai.com/api/reference/resources/realtime/translation-client-events
- https://developers.openai.com/api/reference/resources/realtime/translation-server-events
- https://api-docs.deepseek.com/news/news260424/
- https://api-docs.deepseek.com/api/create-chat-completion/
- https://platform.claude.com/docs/en/build-with-claude/working-with-messages
- https://platform.claude.com/docs/en/api/migration-2026-10-21
- https://aistudio.google.com/docs/deprecations (Argon: 2026-12-15)
- https://developer.apple.com/documentation/replaykit/rpbroadcastsamplehandler
- https://developer.apple.com/documentation/technotes/tn3187-migrating-to-the-uikit-scene-based-life-cycle

## Remaining gate

Stage16B-2: review error classification without duplicate billing, native realtime target language/handshake work alongside 16D, compatible content parts, positioned schema and stream resource/performance protections. Continue 16C data storage/backup, 16D audio, 16E screen/PiP, 16F media and permissions, 16G UI/offline, 16H actual iOS tests, 16I toolchain/signing. No formal release build until core risks resolved; diagnostic unsigned compilation can be run separately when authorized. Never claim a valid Team/App Group or background PiP from static checks.
