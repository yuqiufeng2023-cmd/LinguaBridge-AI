# Stage 12A device checklist (not executed)

- Compile and sign both iOS targets, verify no new entitlements.
- Use iPhone with authorized Apple and separately authorized cloud dynamic PiP; play long varied subtitles for 30, 60, 120 minutes. Compare Instruments memory high-water mark, allocations, request counts and energy against 11Z, not just UTF-8 accounting.
- Trigger memory warnings using Xcode/device tools where supported. Verify valid caption stays visible, stale captions do not reappear, optional text and raster caches clear, active native ownership and admission timing are unchanged. In-flight work may refill cache normally.
- Test mixed Chinese/Latin long captions, repeated short cues, pause/resume, segment changes, cloud authorization withdrawal, timeout and close/reopen. Confirm no unauthorized provider switch, duplicate worker or feedback loop. No added media duration limit.
- Record OS, device, language pair, elapsed time, memory, thermal/energy observations and provider requests. Treat cache eviction as a possible increase in repeat cloud calls; stop on abnormal behavior.
