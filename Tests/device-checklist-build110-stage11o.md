# Stage 11O device checklist (not run)
- In Xcode build app and BroadcastOCR extension against the intended iOS SDK.
- On iOS 18 and 27 devices test Italian/English to simplified and traditional Chinese, plus other supported source pairs; verify actual Vision capability list and successful combined request.
- Compare same clips with 11N: original-only, Chinese-only, both languages, mixed names, cropped overlay markers and Latin-only overlay fragments. Verify no new translation of detected CJK, no unauthorized display, and note remaining feedback cases.
- Verify ordinary region OCR and fixture diagnostics still use their original language plan.
- Measure OCR time, missed short subtitles, CPU, memory and thermal impact, especially when accurate recognition is selected. Confirm existing freshness watchdog remains effective.
- Test long Latin-prefix translations and verify invalid bounded captions are never displayed or cached; verify valid Chinese long captions retain existing length policy.
- Test pause, resume, revoke, source change, page change and broadcast termination. No existing authorization duration should be extended.
