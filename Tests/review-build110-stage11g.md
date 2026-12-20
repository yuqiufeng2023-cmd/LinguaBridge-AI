# LinguaBridge AI v0.9.11 Build 110 — Stage 11G

Baseline: exact Stage 11F ZIP (423 files); all 422 prior manifest entries verified before editing. Original archive unchanged.

## Reference and scope
- Apple SwiftUI AppStorage / Foundation settings: https://developer.apple.com/documentation/swiftui/appstorage and https://developer.apple.com/documentation/foundation/accessing-settings-from-your-code — independent local presentation preferences.
- VLC for iOS subtitle settings: https://docs.videolan.me/vlc-ios-user/basic/settings.html — reusable subtitle appearance configuration. No third-party code copied or dependency introduced.
- Apple PiP ContentSource: https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/contentsource-swift.class — system-controlled window, not arbitrary cross-app overlay. Existing PiP path unchanged, pending native validation. AVPlayerItemVideoOutput fast path and additional OCR deduplication deferred; existing duplicate-frame rejection retained.

## Production changes
- Five versioned local AppStorage preferences for region video OCR only: original/translation/bilingual mode, on-video visibility, top/bottom position, font (14–34 pt), background opacity (0–100%). Defaults remain translation, visible, bottom, 18 pt and 78% opaque. Other subtitle export, speech, screen capture, PiP and provider preferences are independent. No subtitle text, file paths or keys saved by this feature.
- Numeric reads and writes validated before display and slider use, including nonfinite values. Unknown language values fall back to translation. Normalize on page appearance; no new translation requests initiated by preference changes. Reset only these five values.
- Expanded player has a compact subtitle menu (mode, visibility, position, +/-2 pt, +/-10 percentage points, reset). Normal layout retains precise sliders. Same player and translation host; no additional decoder or modal settings sheet. Native menu layout/availability needs device testing.
- No new total duration cap; existing foreground-only video OCR and experimental cross-app PiP limitations remain. No provider, playback, OCR, watchdog or background pipeline modifications.

## Verification
See build110-stage11g-test.log. Linux Swift smoke verifies key uniqueness, three language modes, isolated UserDefaults reopen and reset, bounded style and invalid values. This does not execute SwiftUI AppStorage, menu or iOS frameworks. No Xcode/iOS SDK compilation, real API, device run, signing or GitHub upload.
