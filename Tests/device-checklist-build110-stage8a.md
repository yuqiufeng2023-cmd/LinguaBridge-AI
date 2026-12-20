# Stage 8A device verification (not executed)

- Sign both app and BroadcastOCR extension using registered shared App Group; verify system picker can find the extension.
- Test portrait and landscape selection against actual visible subtitles. Confirm no capture or translation starts without the system broadcast action and cloud consent (if selected).
- Switch to a non-sensitive external player with short and long Italian/English subtitles; return to main app and check fresh/stale status. Test pause/resume, rotation, screen lock, app termination, static screen, repeated broadcast start/stop and invalid configuration.
- Verify no stale translation appears after pause, expiry, source change or consent cancellation. Compare native OCR callback and presentation timestamps under load.
- Separately test native PiP with capture stopped, including errors and screen-capture detection. Do not attempt concurrent real caption rendering until verified safe and supported.
- Check Apple Translation language packs, selected provider handling and energy/thermal usage. Record device and OS version, actual observed results and failures; no unsupported background claims.
