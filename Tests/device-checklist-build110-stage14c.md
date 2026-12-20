# Stage 14C device checklist (not yet executed)
- Native realtime, opt-in reconnect: switch Wi-Fi to cellular during speech, then reverse; verify confirmed captions, exactly one marker per outage when attempts fail before ready, no old audio replay, and visible no-replay warning.
- Keep network unavailable through both retry attempts; confirm no third automatic retry and manual recovery remains possible.
- Restore connectivity after the first failed handshake; verify actual recording resumes only after ready and new audio is translated.
- Stop or leave screen during either backoff; verify no microphone/socket restart. Background/suspend near session deadline; verify no expired restart.
- Confirm TLS/auth errors and user cancellation do not enter native retry policy. Check 429 quota versus explicit rate-limit, 503 long Retry-After, and dropped HTTP response behavior using controlled fixtures; inspect provider usage without promising zero billing.
- Check fixed-language/automatic direction stop-on-disconnect, saved subtitles, audio route and headset changes. Test native playback and the pre-existing 10-minute budget. Build/sign with Xcode before real-device tests.
