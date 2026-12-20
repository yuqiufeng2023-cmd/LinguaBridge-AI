# Stage 11B native test extension — pending

Run Stage 11A checklist plus:
- Play local video with embedded Italian subtitles; pause/resume rapidly during decoding, OCR and cloud/Apple translation separately. Check old results cannot be accepted after observed interruption and two distinct frames are required after resume.
- Simulate actual buffering from slow external storage, if possible. Verify no new translation admission while waiting and no old request result reused. Distinguish cancellation request from actual provider cancellation.
- Seek during a pending request, verify existing explicit restart requirement and owner drain.
- Verify rotation and subtitle crop on portrait/landscape files, unsupported codec error and external USB file access. No new format support claimed.
- Stop/leave/reopen during KVO activity; confirm no old observer influences new scan, no stuck native owner, no crash.
- Verify error recovery budget, watchdog expiry and permanent errors during interruptions; profile actual clearing latency and CPU/memory, do not assume immediate blanking.
- Build in Xcode and test on supported iOS devices; no native results recorded yet.
