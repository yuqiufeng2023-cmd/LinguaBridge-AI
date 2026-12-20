# Stage 15C — device acceptance checklist (not yet executed)

- [ ] iOS 18 and iOS 27: switch from interpreter tab during single capture, continuous capture, typing and slow translation; verify recording stops, input/queued originals remain, no stale result or history entry.
- [ ] During interpreter capture trigger the automatic screenshot shortcut; verify top-level presentation and audio release. Repeat with native LiveView and camera modal already presented; verify no hidden audio session or unexpected dismissal.
- [ ] Submit manual screenshot while automatic screen sheet is presented; dismiss, verify manual import once. Test both actions while app foreground/background, protected file, busy photo OCR and photo picker.
- [ ] Photo OCR ordinary and positioned translation: change provider/language via available navigation, cancel, edit OCR text, return to tab; check old result never overlays newly selected text.
- [ ] Camera/microphone/speech/photos permission grant/deny/revoke; file picker cancellation; back and dismiss gestures; app background and return.
- [ ] Text comparison, offline packs, all supported API engine choices, facing interpreter flip/typing, native realtime session history save/close.
- [ ] Audio/video import, live and batch translation, subtitles edit/export, region OCR and screen broadcast/PiP; ensure features are independent.
- [ ] History selection/delete/export, phrases, backup/restore, model configuration and key migration; check no unexpected paid requests.
