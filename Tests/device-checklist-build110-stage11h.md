# Stage 11H device checklist (not run)
- iOS 18 and current iOS: Xcode compile/type-check, launch, native output attachment and normal playback audio/video.
- Default-off compatibility path: baseline playback, crop, translation, full/normal layout, preference persistence.
- Eligible 1080p H.264 and HEVC landscape (including SDR/HDR): compare OCR crop and actual frame timing with generator, verify no inversion, color/crop mismatch, or blank screen; check output status. Compare CPU, GPU, memory, energy and dropped frames over >=30 minutes, not just speed.
- Portrait with transform, 4K, anamorphic/padded aperture, multi-track and unsupported metadata: compatibility path; still play formats previously supported.
- Low FPS, stalled output, invalid timestamp or buffer: fallback once per scan; previous cue cleared; no mixed-source confirmation or duplicate request storms. Restart explicitly to re-enable experimental mode.
- Seek rapidly, pause/resume, buffer, expand/collapse, stop/restart, background, memory warning, replace video and close during native render: no stale cue, detached output, no additional active worker, audio unaffected. Existing PiP limitation unchanged.
