# Stage 11E device verification (not executed)

- iOS 18 and newer iPhone/iPad: build, open supported local file, start Apple OCR and verify installed-language behavior; repeat with explicitly selected cloud provider.
- Toggle expanded player during play, buffering, pause and active translation. Verify no second player, audio interruption or unintended scan stop; exit and re-enter repeatedly. Check portrait/landscape safe areas and compact layout.
- Change font 14/18/34 pt, opacity 0/78/100%, top/bottom and original/translated/bilingual modes; verify only presentation changes and no additional requests. Check long Chinese and Italian text and native transport controls.
- Seek forward/back, repeat a same-text cue, seek while paused, rapidly scrub while a request is pending, then resume; observe stale caption clearing, one worker at a time, current cue admission and exact cache reuse. Check native notification delivery and small seeks. Record time to first new translation.
- Stop while seeking, leave page, background/foreground, memory warning, failed/end playback and stalled native worker. Verify no auto-resume after explicit stop, no new requests after revocation, release and new file selection only after drain.
- Measure actual OCR latency, resource use and energy over long playback. Do not treat portable tests as device evidence.
