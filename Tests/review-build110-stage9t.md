# LinguaBridge AI v0.9.11 Build 110 — Stage 9T

Baseline: exact Stage 9S archive, SHA-256 manifest checked before changes. No change to deployment target, build, providers, permissions, player engine or signing.

## Reference design
- AndroidX Media3 lifecycle cleanup: https://developer.android.com/media/implement/playback-app and https://github.com/androidx/media/blob/release/demos/session/src/main/java/androidx/media3/demo/session/PlayerActivity.kt
- Apple memory warning guidance: https://developer.apple.com/documentation/xcode/responding-to-low-memory-warnings
- SwiftUI importer cancellation: https://developer.apple.com/documentation/swiftui/view/fileimporter(ispresented:allowedcontenttypes:allowsmultipleselection:oncompletion:oncancellation:)
Independent implementation; no third-party source or dependency imported.

## Changes
- `RegionLiveVideo.swift`: create AVAssetImageGenerator per scan only, preserving original configuration. Stop cancels generation and drops the view's reference; natural scan exit drops its reference too. The task retains generator, player and security-scope lease until native work returns. Existing scan/child worker ownership and cancellation protections remain unchanged. Ordinary non-active transitions pause the player and stop OCR, retain the video for explicit restart; no background translation or automatic API invocation.
- Explicit UIKit low-memory notification: stop scanning and translation, revoke pending selection, cancel loading, pause/detach the player item and clear the view's player, generator, preview, cache and security-scope references. Reopening requires user selection after draining. Not a guarantee that all native memory is immediately reclaimed; the current native call may still retain objects. No video file is deleted or modified.
- `RegionVideoLifecycle` in `PositionedTranslation.swift`: view visibility and one pending selection gate. Reject unsolicited selections, selection callbacks while inactive, and callbacks after background revocation, memory pressure or dismissal when no new selection is pending. Cancellation callback clears the selection state; no reliance on success completion for cancellation. Actual SwiftUI callback order and cancellation across two successive presentations remain device-test items; no cross-presentation UUID claim. Open result checks session and visibility before installing player. No automatic resumption.

## Verification
Stage 9T portable tests passed 20,000 lifecycle/selection iterations; Stage 9S, 9Q and 9R targeted production-policy regressions passed. 25 production Swift files parsed; shell scripts parsed. See test log. Full historic suite not run. No iOS SDK build/type-check, signing, iPhone tests, real API request or GitHub push.

## Device checklist / next
- Cancel picker repeatedly, open from Files/U disk, background during selection or loading, dismiss/reopen; verify no unsolicited playback, button unlocks, actual callback order and scope cleanup.
- Repeatedly start/stop OCR while video continues playing, background/foreground during active OCR, and seek; verify playback position, no stale subtitles, no duplicate worker, no automatic network request.
- Inject memory warning during playback, native frame/OCR, pending translation and open; verify video detaches, UI explains reselect, no restart before drain; measure resident memory and actual native release. A non-returning native call can still block replacement work.
- Prioritize iOS integration and remaining functional gaps, including cross-app background live translation; portable simulations alone do not validate device behavior.
