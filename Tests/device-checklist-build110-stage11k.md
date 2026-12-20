# Stage 11K device verification (not executed)

- Build on supported Xcode/iOS SDK; test foreground one-shot preview, synthetic/diagnostic, live foreground and explicitly approved dynamic modes separately.
- Confirm Chinese/Italian, mixed punctuation, explicit line breaks, accented letters, emoji/combining characters, RTL and very long unbroken words. Verify complete readable layout, vertical centering, no clipping or marker overlap; overflow notice instead of partial translation. Existing upstream 120-character cap may already shorten text.
- Resize PiP from compact to larger and back, portrait/landscape rotation, restore app and pause/resume. Confirm actual callback dimensions, no recreation or repeated flush caused by unchanged size tier, no stale caption on current cue changes.
- Use non-sensitive test content; confirm markers and full-caption feedback digest remain effective on line wrapping. On overflow verify no digest for undisplayed text is renewed and no feedback loop. If marker recognition or feedback filtering regresses, stop dynamic experiments.
- Revoke authorization during drawing, pause, stop, replace producer run, simulate network timeout and memory pressure; verify existing cleanup/failure behavior and no additional requests. Measure first-caption latency, redraw cost, and real power before default promotion. Do not assume PiP remains active in background.
