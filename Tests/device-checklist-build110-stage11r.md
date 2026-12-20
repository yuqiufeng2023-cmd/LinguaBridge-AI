# Stage 11R device checklist (not yet executed)

- On supported iPhone, test explicitly authorized dynamic PiP Apple and cloud modes separately. Confirm short cues unchanged and same engine remains selected.
- Inject/test naturally occurring translated cues of 119, 120, 121, 180, 240 and >240 graphemes, mixed Latin/CJK, long proper names, emoji and combining marks. Check no partial grapheme, no Latin-only page, ellipsis when clipped, expected fallback when no safe full plan fits.
- Test small/large PiP sizes, all existing font settings, resize, pause/resume, close, background/foreground transitions and fast changing cues. Confirm old page cannot appear after cue changes, not all pages necessarily shown before cue expiry.
- Overlap subtitle overlay with OCR region and test partial crop/marker loss and exact page digest checks. Monitor feedback loops and compare actual OCR/API counts and power with 11Q. No production guarantee from synthetic tests.
- Confirm one-shot and in-app video region OCR behavior unchanged, no playback total time limit, and no new capture permissions or cloud provider fallback.
