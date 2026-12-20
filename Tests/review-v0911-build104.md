# LinguaBridge AI v0.9.11 — Build 104

## Scope and changes
Base: complete Build 103 ZIP. Only targeted Gemini audit corrections; all six Build 103 feature additions retained. No GitHub publication, Xcode build, Apple SDK typecheck, live API, or iOS device execution.

1. SpeechController: avoid creating a zero-frame tail recognition request when stopping during continuous rotation. A stopped rotation cannot decide whether its tail is empty until the capture gate closes and all admitted tap callbacks complete. `deferredFinal` preserves the old result until router close; stale recognition callbacks ignored; session ID checked for late drain completion. Existing eight-second deadline bounds drain waiting and interruption retains original for review. A failed buffer is explicitly reported instead of silently finalizing. Nonempty tail remains recognized once, with the original capture engine stopped.
2. Gemini SSE: ignore empty and FINISH_REASON_UNSPECIFIED candidate finishReason values as nonterminal. Still require STOP and valid complete text, reject safety, truncation, MAX_TOKENS, and unknown terminal values. No automatic retry.
3. OpenAI streaming usage: compare official hostname case-insensitively, consistent with existing credential scope / configuredBody. Header/body transport fixtures assert include_usage with lowercase, uppercase, and mixed case.
4. Apple offline: on foreground return, language-pair changes, and job completion/cancellation, refresh language pack status with LanguageAvailability, without launching a download or a cloud request. Use task identity and cancellation checks to reject stale pair results. This SwiftUI lifecycle behavior remains untested on Apple SDK/device.

## Deliberately deferred suggestions
- SSE URLSession.AsyncBytes iteration: no measured performance problem; replacing transport with a delegate is a wider change and requires device profiling, bounded buffer and cancellation tests.
- Notification nested MainActor task: existing active recording ownership and session checks remain. Changing to synchronous notification delivery can change ordering against the view's interruption observer; verify actual interruption lifecycle on iOS before changing. No claim that these performance risks are resolved.

## Verification
All 17 production Swift files parsed; Info.plist and PrivacyInfo.xcprivacy parsed. Original six smoke executables, eight XCTest tests, locked controller mock groups, ordinary speech mock, feature parser / VAD / glossary, and HTTP transport fixtures executed separately with exit code zero. Added no-tail stop, admitted callback final-before-append, duplicate stale final, empty drain, cancellation during drain, Gemini nonterminal and abnormal finish reasons, and three official-host capitalization variants. Linux mocks do not execute Apple Speech/AVFoundation/Translation or native URLSession.AsyncBytes; real latency, audio tail accuracy, notification ordering, WebRTC SPM resolution/linkage, language pack readiness, camera, App Store compliance and build remain unverified. No paid API request.
