# Device checklist — pending (not executed)
- Compile both app and broadcast extension using supported Xcode/iOS SDK; check tap closure capture and converter API types.
- Run native OpenAI/Gemini and fixed-language/automatic dual-direction capture; compare baseline 14A PCM frame count, timestamps, VAD and final captions with identical input, including silence, short words and manual stop.
- Exercise 44.1/48 kHz, supported Bluetooth routes, route change, interruption, cancellation, failure, immediate restart, and varying input frame lengths. Verify no stale output or duplicates and unchanged tail drain.
- Instruments Allocations/Leaks and Energy Log: baseline 14A vs 14B, same release build, device, model, input, display and network; warm up and measure repeated 10-minute sessions. Record peak and steady RSS, allocation count, CPU, energy and dropped frames. No battery-saving percentage until measured.
- Verify tap/generation teardown releases scratch after admitted callback completes; verify no overlap and preserved history. Confirm 8192 frame cache policy and temporary large buffer lifetime.
- Check OCR region/video/PiP unchanged and normal playback duration. Record all failures before release.
