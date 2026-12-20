# Device checklist — Stage 12D
- Test Chinese→Italian and Italian→Chinese locked ASR/text translation, plus automatic direction; compare accepted subtitles and history with 12C.
- Simulate slow provider, timeout at 35 seconds, cancellation that exits promptly vs fails to exit within 5 seconds; verify no replacement worker overlaps local old task, expired marker once and later source retained. Check late partials and finals are ignored, including after stop and reopening view.
- Queue several utterances for >60 seconds; confirm old originals remain and skipped translations do not pollute context. Two identical genuinely spoken utterances both retain separate numbers. Exercise 24-item circuit and permanent failure.
- Stop/restart while delayed translation is cancelling; locked session must refuse until old worker exits, without clearing existing captions. Verify real network cancellation/billing separately, and test native realtime audio independently.
- Measure latency, memory, CPU and energy on device; no inferred savings from mock tests. Verify Xcode/iOS SDK build and Apple native features independently.
