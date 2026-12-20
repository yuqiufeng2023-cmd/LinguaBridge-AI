# Stage 8C device checklist (not yet executed)
- Sign both targets with the same App Group; build with Apple SDK on supported iOS.
- Run ordinary OCR with Apple language packs installed; confirm fresh matching captions, expiration, and cancellation on app exit and stop.
- Use a non-sensitive test page and opt into a cloud engine; cancel consent, change engine/session, and verify obsolete requests never start. Inspect mocked or controlled service logs for request counts.
- Change subtitles while an engine is responding; old result must not repaint another source. Repeat unchanged frames; do not renew expired lease without a new frame.
- Use a source exactly matching prior output; confirm conservative suppression. Test partial overlays and marker outside crop; document remaining failures (not authorization for coexistence).
- Stop capture and preview a fresh caption using PiP. Check 20-second expiry and foreground exit; confirm no real captions in synthetic Stage 8B mode.
- Run Stage 8B coexistence checklist on physical device; do not enable real background translation until verified.
