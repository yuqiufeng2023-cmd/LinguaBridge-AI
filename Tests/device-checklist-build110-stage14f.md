# Stage 14F — Outstanding pre-release acceptance gates

- [ ] Run remaining 117 groups from Stage 14F regression plan with confirmed exit statuses in a fresh directory; repeat 12A individually; confirm no missing/duplicate shard result files.
- [ ] Run the updated GitHub workflow on an authorized repository; verify hosted Swift availability, five Linux shard artifacts and macOS dependency gate. Inspect duration, queue and CI minutes. Consider verified SHA pins for actions separately.
- [ ] On macOS with iOS SDK 18 or later, build simulator Debug and device Release, check both bundle validation logs, inspect Xcode diagnostics and dependency resolution.
- [ ] Inspect archive privacy report and extension manifest reasons, embedded ReplayKit configuration, package versions, actual signed entitlements/provisioning and App Group access on device. Review third-party privacy declarations and actual external data handling before distribution.
- [ ] Test installation and launch on iOS 18 and 27; test supported iPad layouts, keyboard/IME, modal navigation, 0/180-degree mode, history save/clear, network interruption, all configured translation engines, OCR capture and PiP, video playback and subtitle modes. Verify actual permissions and consent prompts, cancellation and credential isolation.
- [ ] Compare real iPhone translation quality, audio tail retention, memory, energy and network recovery; no improvement measurements are claimed from portable tests.
- [ ] Confirm intended signing/distribution route before producing a distributable package. An unsigned IPA is not a ready-to-install signed app.
