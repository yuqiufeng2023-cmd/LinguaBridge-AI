# Stage 11F device checklist (not yet executed)

- Open a local Italian video with burned-in subtitles; choose Chinese, test Apple and separately configured cloud engine. Compare 11E versus 11F with the same video, crop and device, count missed short cues and time from appearance to translated caption.
- Include 0.3/0.5/0.8/1/2-second cues, repeated text, blank frames, OCR noise, and clips with rotated orientation. Record CPU/thermal impact and actual request counts. No assumed speed or battery result.
- Rapidly seek forward/backward, pause, buffer, resume, enter/exit expanded page while a request is outstanding; verify old text is not restored and new valid text does not clear because of a delayed seek event.
- Simulate local decode failure, cancellation, backgrounding and memory warning; verify original backoff, single worker ownership, and no unintended cloud retry.
- Exercise 11E caption styles, Apple offline installation and video-audio translation separately. Confirm no new duration cap.
