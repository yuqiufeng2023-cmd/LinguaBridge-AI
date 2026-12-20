# Stage 14E device checklist (not executed)
- [ ] iOS 18 and 27: type then immediately switch tab; no delayed request; return retains original.
- [ ] Type, change provider/model/style/stream within 1.2s; no request until fresh edit or explicit send; test same provider ID with changed settings.
- [ ] Open offline, media, region or comparison while typing; keyboard closes, no hidden automatic request.
- [ ] Open automatic screenshot screen overlay during a text request; no stale progress/preview/final/history/audio after cancellation.
- [ ] Change app to background during debounce/stream; no replay on return. Check transient inactive scene and notification center.
- [ ] Confirm same-language dialog; unchanged request works once; changed context rejected. Dismiss via outside tap/cancel.
- [ ] Verify ordinary manual and automatic send, explicit retry, compare adoption, model labels and history preservation.
- [ ] Verify Chinese IME composition, keyboard close/focus, remote/local 0°/180°, send near keyboard, draft recovery, clearing confirmation, history save failure, media/region/PiP flow.
- [ ] Inspect actual network traffic and billing separately; cancellation does not guarantee no charge.
