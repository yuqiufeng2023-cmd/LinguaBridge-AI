# Stage 15A — SDK compatibility preflight

Baseline: recovered exact Stage14F2 archive (677 files); all 676 baseline SHA-256 manifest entries verified before edits. All 25 production Swift files, Xcode project, deployment target (18.0), dependency pins and previous 135 regression commands retained unchanged.

## SDK review
- Apple Translation: UI-bound `translationTask` / `LanguageAvailability` is the iOS 18 baseline; direct installed-language TranslationSession is guarded by compiler >=6.2 and iOS 26 availability in RegionPiPPreview, and the corresponding Apple dynamic PiP entry is guarded in RegionCaptureView. Retain the explicit no-cloud fallback policy. No changes to language pack/translation lifecycle.
- AVAudioSession: Speech.swift and Live.swift already guard allowBluetoothHFP and preserve allowBluetooth for older OS versions. AVAudioApplication microphone permission is used. Physical audio routing and interruptions require devices.
- SFSpeechRecognizer remains the baseline; do not introduce iOS 26 SpeechAnalyzer or iOS 27 CaptureInputSequenceProvider until the existing release is built. Camera uses DataScanner isSupported/isAvailable guards; Vision OCR stays separate. ReplayKit broadcast sample processing, PiP support, App Intents, AVAsset export and security-scoped file access require full app and extension build and device validation; ReplayKit does not guarantee protected video capture or uninterrupted background operation.
- New compile-only Swift probe verifies representative Apple interfaces, not every production symbol. Python preflight validates both SDK version strings, minimum 18, equal versions, existing SDK directory and uses xcrun swiftc -typecheck with Swift 5 and arm64 iOS 18 targets (device and simulator). Compiler guards reflect the existing production policy. It fails before full build on unsupported SDK/symbols. Simulator typecheck is not simulation of system translation. Actual SDK probe can reveal additional availability issues, not certify them in advance.
- Build script invokes preflight before xcodebuild builds; manual workflow runs nine portable fixtures and retains sdk-preflight.log. No new dependencies, no cloud workflow triggered.

## Evidence
9 new mocked preflight fixtures, 10 prior runner fixtures, 20 prior bundle fixtures pass. Swift frontend parse of SDK probe and 25 production sources and build shell syntax pass. Actual preflight on Linux fails closed because xcrun is absent. Prior 135 group evidence retained; not rerun this stage. No Xcode, actual Apple SDK typecheck, IPA, real API or on-device verification. No GitHub upload.

## References (consulted, no external code copied)
- https://developer.apple.com/documentation/translation/translating-text-within-your-app
- https://developer.apple.com/documentation/translation/translationsession/init(installedsource:target:)
- https://developer.apple.com/documentation/avfaudio/avaudiosession/categoryoptions-swift.struct/allowbluetoothhfp
- https://developer.apple.com/documentation/speech/recognizing-speech-in-live-audio
- https://developer.apple.com/documentation/replaykit
- https://github.com/dougholland/SwiftUITranslation (public sample README; translation session approaches and simulator caveat)

Next: Stage 15B third-party dependency and compiler risk checks; Stage 15A real SDK gate remains pending on macOS.
