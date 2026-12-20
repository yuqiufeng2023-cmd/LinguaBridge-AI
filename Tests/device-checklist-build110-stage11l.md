# Stage 11L device verification (not executed)

- Compile with supported Xcode and iOS SDK. Exercise synthetic, foreground one-shot, embedded live, and explicitly approved dynamic modes separately.
- Change all five size choices and four themes, navigate out and back, relaunch, and reset. Confirm consistent settings at both entry points; corrupt the two keys in a development environment to test fallback. Confirm no caption content is persisted.
- Check Chinese, Italian, emoji, RTL and multiline captions at both render-size tiers, with pause/resume and backpressure. Ensure full text fits or overflow notice appears, no marker overlap, no stale frame on authorization change. Confirm only visual caches invalidate, not cue identity or playback; manual size ignores render-size hints.
- Test feedback filtering for every palette using non-sensitive content. Both marker bands must remain legible; if any feedback loop occurs, stop the experiment. No guarantee that wrapped or colored text is OCR-equivalent.
- Test stop, memory warning, background, restoration, producer run replacement, and native pause. Confirm no extra translation requests caused by style change. Validate actual power, frame generation cost and readability before release.
