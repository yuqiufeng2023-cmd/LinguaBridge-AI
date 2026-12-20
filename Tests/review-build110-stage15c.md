# Stage 15C — UI entry and operation lifecycle review

Baseline: exact Stage15B archive; all original manifest entries verified before changes. No feature removal, new dependency, deployment target change or API protocol change. Modified API.swift, LinguaBridgeApp.swift, ScreenshotTools.swift and CI workflow; all other production Swift source bytes remain unchanged.

## Findings and changes
- Explicit root tab visibility binding now covers both the screenshot and face-to-face interpreter tabs. Presenting the root screen translation sheet or selecting another tab revokes the underlying interpreter operation, stops recording/playback, preserves typed drafts and queued continuous speech using existing recovery logic, and retains the visible unconfirmed single-utterance text when available. Gate microphone, text entry, auto-submit, translation callbacks and OCR entry by visibility. Nested LiveView has its own lifecycle; simultaneous system presentations and true microphone release timing remain device tests.
- Manual screenshot inbox routing no longer selects the photo tab underneath the root screen translation sheet; it is checked again on dismissal. Photo inbox intake requires visible foreground, no busy job, photo selection or submodal; retry on foreground and visibility. Two inboxes retain existing distinct authorization and expiry rules. An unread or busy inbox may require manual import; no new automatic API submission or retry.
- Screenshot translation captures exact source, language direction, provider configuration and positioned mode. Stale results are rejected, and language/provider changes cancel active work and clear obsolete result/overlay. Positioned translation revalidates OCR source at dispatch and before mapping output. Existing request ID guards remain. SwiftUI value capture and event ordering require runtime validation, especially rapid navigation/config changes. Cancelled requests may have been billed.
- Separate Linux CI check before the first historical regression shard. Original 135-command plan unchanged.

## Static entry review
| User operation | Source route / implementation | Verification remaining |
|---|---|---|
| Text, paste, model switch, multi-model comparison | MainTabs → TextTranslationPage → CompareView | real IME, results, errors and return |
| Single / continuous listening, facing-screen text | InterpreterView → mic, panel, SpeechController | permissions, interruptions, queue recovery, flip |
| Native real-time interpretation | InterpreterView → LiveView | live engine auth, reconnect, history prompt and microphone arbitration |
| Camera, photo, OCR, overlay | ScreenshotView → CameraView, LiveCameraScanner, PositionedPreview | actual camera, PhotosPicker, export |
| Region, full screen and shortcut | TextTranslationPage → ScreenTranslationView → RegionCaptureView / RegionLiveVideoView | system broadcast, App Group, PiP, both shortcut paths |
| Offline translation | TextTranslationPage / ScreenshotView / feature engine pickers → OfflineTranslationView | downloaded/missing packs, explicit language, offline network |
| Audio / video | MediaTranslationView → MediaTranslationModeView / LiveVideoAudioView | file import, realtime/batch playback, subtitle editing/export |
| History, favorites, phrases | HistoryView / PhraseBookView | save/restore, deletion, sharing |
| Settings | SettingsView → ProviderEditor, BackupView, UsageView, VoicePickerView | keys, backup, permissions, model selection, voice |

## Evidence
135 pure Swift request-context assertions; 16 static UI wiring checks; Stage14E 4,288 combinations (8,577 assertions) plus 11 wiring checks; 55 build/SDK/dependency mock and policy tests pass. Production Swift syntax (25 files), shell syntax and plist syntax pass. No full historical regression rerun, actual iOS SDK typecheck, Xcode build, true SwiftUI interaction, real APIs, signing or device tests. No GitHub push. Swift 6 migration warning from 15B remains outstanding.

References, design only (no code copied):
- https://developer.apple.com/documentation/swiftui/scenephase
- https://developer.apple.com/documentation/swiftui/view/onchange(of:initial:_:)
- https://github.com/pointfreeco/swift-composable-architecture/blob/main/Sources/ComposableArchitecture/Effect.swift
