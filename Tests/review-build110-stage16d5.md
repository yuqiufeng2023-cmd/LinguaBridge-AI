# Stage 16D-5 — interruptions and explicit recovery

Baseline: Stage16D4B review ZIP (750 files, 749 baseline manifest entries verified). Changes confined to Live.swift, simulated test harness, CI wiring, review docs. No new dependency or GitHub upload.

## Production changes
- Treat system audio interruptions as a distinct lifecycle event, not a network retry. Interruptions cancel active capture/playback, pending launch, queued reverse direction, early and parallel handoff buffers, sleeping automatic retry, and obsolete session callbacks. Stop does not submit a final commit or automatically replay paid audio. Confirmed captions stay available under the existing history settings; unconfirmed tails/queued playback may be incomplete and are explicitly identified. Existing locked stop path still records unconfirmed segment counts.
- Handle interruption ended notification and shouldResume as informational only, not consent to restart microphone. Manual start is available in foreground when audio services are available; an explicit start after a missed ended notification is allowed to try system activation. Preserve the prior stop warning when the ended notification arrives; duplicate ended does not overwrite status.
- Observe audio services lost and reset. Do not start while lost; retain stopped engine reference while lost and rebuild idle objects after reset, without activating the session. Release only this controller's MediaWorkerGate token. Cancel pending launch on view notification, even before `active` is set.
- Foreground eligibility blocks automatic handoff, retry and permission completion in inactive/background scenes. Inactive now stops established live capture as a privacy-first decision (e.g. Control Center). Normal initial microphone permission dialog is exempt from immediate cancellation; if the grant arrives while scene is still inactive, stop and require manual retry. A background transition cancels the pending permission generation. Late permission results cannot start capture after stop.
- Engine configuration change must not auto-restart a stopped engine even when the sample format is unchanged. Intentionally stopped locked capture during normal final text drain remains exempt. Stale engine notifications are filtered. Existing ordinary explicit network retry remains unchanged while foreground eligible and uninterrupted.

## Verification
- Final Stage16D5: 188 assertions, exact production controller compiled with AVFAudio substitutes, simulated permission callbacks, route and capture lifecycle; no actual phone calls, microphone, API, or native audio service reset. Includes call interruption, inactive and background, lost/reset, stopped engine, playback drain, retry/launch, queued/retained/early handoff, late permission grant, other feature owner, normal locked drain, failure plus interruption reasons. Prior run 186 passed before final diagnostic-only suffix preservation.
- Stage16D1 112, Stage16D2 4,023, Stage16D3, Stage16D3B 215, Stage16D4 50, Stage16D4B 576 and full LockedControllerSmoke all passed after main lifecycle changes, before last diagnostic-only warning patch. Final stage-specific tests rerun after final patch. Four Python build-policy suites 55 passed; all 25 production Swift files parsed after final patch. These are not a full Xcode compile, SwiftUI typecheck, real iOS notification ordering, actual vendor or device tests.
- CI dedicated smoke entry added. All 750 original project files retained; verify new package manifest.

## References
- https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions
- https://developer.apple.com/documentation/avfaudio/avaudiosession/interruptionoptions/shouldresume
- https://developer.apple.com/documentation/avfaudio/avaudiosession/mediaserviceswerelostnotification
- https://developer.apple.com/documentation/avfaudio/avaudiosession/mediaserviceswereresetnotification

## Remaining
- Actual native audio loss/reset ordering, permission prompt timing and foreground handling need iOS 18–27 device validation. No seamless in-call recording or automatic resume promised; unfinished speech requires repetition. Device call/route and real API billing behavior unverified. C-05, B-18 and C-07 remain open for runtime verification and broader recovery. C-03 playback-mode parallel capture and physical continuity remain open; no new fix for those in this stage. Next: Stage16D6 local speech recognition / segmentation (C-06, C-13 and related tail/timeout work).
