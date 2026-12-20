# Stage 8G foreground display device checklist (not yet run)

- Start region OCR and enable Apple foreground translation. Verify marker and new translated text; when source disappears or mailbox clears, text must clear on next valid poll.
- Pause or stop broadcast; verify no caption returns after stop. Return to foreground after leaving app; translation must require explicit restart.
- Switch engine after stopping. Old asynchronous completion must not populate new renderer.
- Repeat with long output; diagnostic displays at most 120 characters, oversized input fails closed. One-shot native caption handoff remains governed by existing capture-stop conditions.
- Confirm synthetic coexistence probe still carries no OCR text. Real caption PiP must not be enabled with ordinary capture running.
- Verify previous batch and rolling audio/video modes, image translation, shortcuts, keyboard and live interpreter on device before release.
