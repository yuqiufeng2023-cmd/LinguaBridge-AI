# Build110 Stage16I-1 — strict release audit and build-gate repair

## Scope and evidence
Baseline: exact Stage16E7G ZIP, 903 files; all 902 listed SHA-256 checks passed before edits. 135 distinct audit IDs preserved (Muse 121, Gemini 8, Dola 6). 46 previously generic/unreviewed rows now have targeted source observations, not proof of resolution. 49 tracker rows revised in total, including other relevant existing entries. This round uses the existing audit tracker and current production sources; the three original full reports were not independently recovered/re-read in their entirety. Prior claims are not treated as fresh test results. No native compile, signing, paid API, device test or GitHub push.

## Confirmed defects / fixes in this round
1. Built-bundle validator previously accepted host/extension with the same incorrect app-group or matching incorrect bundle IDs. It now pins the reviewed IDs/group and deployment minimum, validates permissions, background modes, experimental marker, extension principal, notices and rejects a symlink executable. Synthetic tests include wrong-but-matching IDs/group and ordinary/experimental isolation. This is metadata validation, not signature or Mach-O validation; re-signing that changes IDs/group requires an explicitly reviewed matching policy, not bypassing this gate.
2. The old isolated native SCK typecheck had become incomplete: RegionNativeCaptureProbe references RegionLivePiPInput and RegionLivePiPControls in another host file. Replace it with actual entire app + extension generic simulator/device builds in a distinct experimental-check mode. Both modes explicitly choose their host plist and compile flag; experimental checks require SDK >=27 and never package an IPA. Workflow gates normal packaging on experimental full compile (also runs actual hosted XCTest first). GitHub official runner list includes xcode-27; choose that instead of floating macos-latest, log actual Xcode/SDK. Runner access and exact patch not verified. Increased CI budget to 90min; actual usage may increase.
3. GitHub removed Node20 runtime. Update pinned checkout to 08c6903cd8c0fde910a37f88322edcfb5dd907a8 (v5.0.0), upload-artifact to b7c566a772e6b6bfb58ed0dc250532a479d7789f (v6.0.0). Both exact action.yml files specify node24. Preserve contents: read, persist-credentials:false, all five invocations pinned. These are reviewed Node24 releases, not claims of latest releases. No actual hosted run.
4. Apple requires scene lifecycle for apps built against iOS27 SDK. Source uses SwiftUI @main App + WindowGroup, hand-authored host plists have no explicit scene manifest. Do not invent a UIKit delegate; add actual hosted UIWindowScene-connected XCTest and update the test gate to six. Still unexecuted native test. Cold launch and multiwindow device behavior remain open.
5. SwiftPM excludes new experimental plist. Update notice (iOS production requires VAD, portable fallback allowed); exact notice presence in built host enforced. No production Swift files modified; no new dependencies.

## Observed this turn
- Python build policy: dependency 22, SDK preflight mocked 9, synthetic bundle/wiring 31, regression runner 17 = 79 passed. Logs in stage16i1-evidence. unittest discovery of hyphenated filenames returned no tests; direct invocation of all four actual suites succeeded, no false success counted.
- Stage16E7G production portable policies: 2416 assertions + 25 static integration checks passed. Stage16H2: 325 portable concurrency/storage checks passed, strict portable compiler gate executed. SwiftPM: 8 XCTest passed (Linux SegmentQueueCore only). All 26 production Swift source files and updated native test file parsed. 174-group plan and eight shards checked for coverage, NOT all 174 groups executed.
- Actual ordinary build, experimental build, and native test command all exited 2 with missing Xcode; no IPA/xcresult produced. New 6 hosted XCTest methods remain unexecuted. No native SDK typecheck, no actual provider calls.

## Release disposition: NOT ready for verified final release
Critical gates before final acceptance:
- Full Xcode 27 native compile for both SDKs and configurations, six hosted XCTest, actual ordinary and experimental bundle validation. Check warnings and cold launch. No feature toggle promotion before actual runtime validation. Run all 174 portable regressions with current sources, retain each result; do not aggregate previous stages into a fictitious fresh run.
- Sign host and extension with actual entitlement/profile matching the App Group; validate on iPhone. Empty DEVELOPMENT_TEAM intentional for unsigned artifact, not proof of installability. No real signing identity assumed. New SCK code is experimental; native frame metadata, background execution, PiP permission/feedback, lock, termination, protected content and memory/thermal remain unverified. Default ordinary build keeps ReplayKit.
- Remaining confirmed design/implementation gaps: Gemini goAway not resumed, OpenAI native handshake ready on session.updated without checking echoed output config, output-language whitelist missing (official limited target set), realtime reconnect recording gap, bounded 12s reverse capture and supported headphones only, native OCR/media tasks can remain stuck; not a claim that all reported bugs are resolved. Further code fixes and true provider fixtures needed; avoid blind retransmission/billing.
- Data: crash gap across configuration/Keychain, genuine corrupt file recovery beyond reread, backup encryption not implemented, synchronous I/O and Keychain status propagation remain. Third-party retention and App Store privacy disclosure cannot be determined from app manifests alone; exact upstream VAD checkout/license tree must be reviewed. Actual Apple offline language packs, denied permissions, AirPods, 5G/Wi-Fi transition, external media and full-screen subtitles must be tested on hardware.
- Optional scope: Chinese-only UI and universal icon, SwiftPM intentionally narrow, SpeechAnalyzer future migration. Not necessarily current bugs. Other ledger findings remain open as noted; no overall completion percentage invented.

## Public references checked
- https://developer.apple.com/documentation/technotes/tn3187-migrating-to-the-uikit-scene-based-life-cycle
- https://developer.apple.com/documentation/uikit/transitioning-to-the-uikit-scene-based-life-cycle
- https://docs.github.com/en/actions/reference/runners/github-hosted-runners
- https://blog.github.com/changelog/2026-09-23-node-20-is-no-longer-available-in-github-actions/
- https://github.com/actions/checkout/releases/tag/v5.0.0
- https://github.com/actions/upload-artifact/releases/tag/v6.0.0
- https://github.com/actions/checkout/blob/08c6903cd8c0fde910a37f88322edcfb5dd907a8/action.yml
- https://github.com/actions/upload-artifact/blob/b7c566a772e6b6bfb58ed0dc250532a479d7789f/action.yml
- https://developer.apple.com/app-store/app-privacy-details/
- https://developers.openai.com/api/docs/guides/realtime-translation
- https://github.com/usespeakeasy/VoiceActivityDetector (public MIT statement; exact pinned source not independently audited)

Next: Stage16I-2 targeted remaining realtime protocol and data recovery fixes, full regression evidence and real Xcode gating before installation. No cloud dispatch authorized in this round.
