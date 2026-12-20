# LinguaBridge AI v0.9.11 — Build 103

## Scope
Local source revision based on Build 102. No GitHub publication, formal Xcode build, paid API request, or iOS device execution was performed.

## Six feature additions
- Apple Translation: separate offline text translation sheet, explicit language download/preparation, installed-pair check before translation, no silent cloud fallback. Actual OS/language-pack availability must be checked on device.
- Continuous speech: reuse the recording engine and audio session across recognition requests; bounded handoff buffer, ordered replay, per-request identity, stop-during-handoff tail recovery, explicit overflow/interruption handling. The system recognizer can still stop independently; zero physical audio loss is not guaranteed.
- Streaming text: opt-in SSE support for OpenAI Responses, compatible Chat (including local), Claude Messages and Gemini. Partial text is provisional; history and speech use confirmed results only. Reject truncation, non-SSE responses, tool output, blocked or incomplete results; no silent paid retry. Positioned OCR remains non-streaming.
- Professional VAD: optional WebRTC/libfvad through revision-pinned VoiceActivityDetector Swift package (af2a72a72542a18d88668e74063c08bfffad53cf). 24 kHz PCM is analyzed via 8 kHz 20 ms frames, but original PCM is never filtered or removed. Adaptive energy fallback if detector unavailable. This is statistical WebRTC VAD, not Silero neural VAD. Package source/API/license reviewed; native resolution/linking/inference not exercised. A package-resolution failure must be fixed in Xcode; runtime fallback cannot fix a build failure. ThirdPartyNotices.txt included.
- Glossary and scene presets: local settings, bounded relevant bilingual terms, conversational/business/medical/travel/legal presets, recognition hints for ordinary system speech, cloud translation prompt integration. No promise of perfect term adherence; Apple offline and legacy direct audio do not receive these prompts.
- Camera: VisionKit live text selection, local recognition, explicit translation of selected area or import to screenshot workflow. No automatic per-frame cloud requests or continuous translated overlay. Device support, permission, and UI must be tested.

## Audit repairs
- Separate active SpeechController interruption ownership from view startup/continuous handling; retain partial recovery text on interruption.
- Normalize Gemini model identifier before component matching.
- Separate visible transcript from archive state for current-model footer; preserve unsaved history.
- Replace periodic caption scroll polling with one-shot trailing updates.
- Serialize Vision OCR and add cancellation checks/requests; a native Vision call may still finish after cancellation.
- Add speech resource teardown safety without globally deactivating another session.
- Preserve audio engine during ordinary continuous recognition handoff.
- Adapt energy floor to sustained background and add optional professional VAD. Noise performance requires measured real audio.
- Use native PasteButton where suitable.
- Expand production-source and controller-mock tests.

## Verification
Swift syntax parse; eight portable XCTest cases; six original smoke groups; locked live controller and ordinary speech controller mock groups; Build 103 parser/glossary/VAD decision tests and four SSE routes through fixture HTTP transport. The original full-script invocation hit the execution time limit after completing the locked controller group. Remaining groups were executed separately and passed; see combined smoke log. The Linux transport fixture buffers local fixture bytes and cannot measure native SSE latency or prove live service compatibility. VAD frame conversion and injected decisions are tested, not the native library. SwiftUI, VisionKit, Translation, AVFoundation, and package linkage cannot be type-checked against the Apple SDK here. No actual accuracy/latency/energy measurement. No new iOS XCTest target claimed.

## Required next verification
Resolve the pinned package, compile on Xcode, test both languages and microphone/earphone routes. Exercise 100 utterances, back-to-back speech, stop/interruption during handoff, low volume and sustained noise, VAD on/off, airplane mode after language download, SSE cancellation and incomplete history exclusion, camera permission and repeated scanning, rapid OCR cancellation, and lifecycle cleanup. Keep previous working IPA as rollback until hardware tests succeed.
