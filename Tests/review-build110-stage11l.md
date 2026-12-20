# Build 110 Stage 11L source review

Baseline: full Stage 11K archive; all 452 entries in the baseline SHA-256 manifest passed before editing. Production edits confined to RegionCaptureChannel.swift and RegionPiPPreview.swift. No source files removed or dependencies added.

## Implementation
- Shared host settings in both floating-caption entry points using AppStorage and standard UserDefaults. Two non-sensitive versioned string keys; unknown values and non-string values fall back separately. Reset returns to automatic and white-on-black. No source/translation text, authorization, identifiers, or API keys stored. Not shared with broadcast extension storage.
- Five size choices: automatic retains the 44/56 render hint behavior; manual choices set internal raster font ceilings 28, 36, 48, 56, retaining the existing 20 pt minimum and bounded complete-text layout. The physical display font depends on system PiP scaling. Four opaque paired palettes, with computed sRGB contrast from 15.53:1 to 21:1. Body only is colored when a layout is visible; the original two anti-feedback marker bands remain black with gray text. Empty text retains original black frame. No transparent PiP background or custom system-window controls.
- Read preferences only on valid render ticks. Invalidate image caches only for actual palette/effective font changes; keep cue identity, permissions, sample timing, playback, overflow notice, final pre-enqueue validation, and feedback-digest policy. Manual size avoids invalidation on irrelevant render hints. Paused/backpressured display waits for next valid tick, not an immediate refresh. No additional translation or OCR requests initiated by this change.
- Existing upstream caption length and experimental authorization restrictions unchanged. Changing text palette or wrapping may change OCR behavior; unchanged marker geometry is not proof of feedback suppression. Use non-sensitive test material and stop on feedback. No changes to playback total-duration policy, engines or background eligibility.

## Public references (independent implementation)
- https://developer.apple.com/documentation/swiftui/appstorage
- https://developer.apple.com/documentation/foundation/accessing-settings-from-your-code
- https://github.com/videolan/vlc-android/blob/master/application/resources/src/main/java/org/videolan/resources/VLCOptions.kt (subtitle size/color settings concept, not copied)

## Verification limits
Portable Swift tests verify 20,000 preference/geometry/cache-policy scenarios, 20 saved setting combinations in an isolated UserDefaults suite, malformed values, reopening/reset, and palette contrast computed from fixed RGB values. Existing Stage 11K/11J/11A/9O/9W/9Z tests run by the supplied smoke script. Production files parsed on Linux, not typechecked against iOS SDK. AppStorage integration, actual UIKit rendering, PiP callback behavior, color reproduction, OCR feedback and background lifetime remain unverified on device. No Xcode build, real API requests, device tests or GitHub upload.
