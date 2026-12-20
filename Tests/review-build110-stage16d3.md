# Stage 16D-3 — partial turn handoff mitigation
Baseline: Stage16D2 archive, prior hash manifest verified (731 entries). Production change limited to Live.swift.

## Changes
- Confirmed C-03: old capture stops before previous ASR/translation/audio drains; next capture waits for a new handshake. Do not claim seamless handoff.
- Chinese/Italian notice tells users to wait for green capture indicator; pending direction no longer suggests capture already switched. Notice also covers startup/finish.
- Explicit optional skip of remaining synthesized audio during queued direction change. Cancels scheduled playback via player.stop(), invalidates old completion epoch, ignores further audio deltas for that ending turn, preserves text events/socket/gate until normal completion. During playback-only drain the explicit skip releases resources through existing stop path; abnormal completion still blocks automatic restart. No automatic replay, no additional microphone capture and no additional requests. Ordinary stop retains playback drain unless user explicitly opts out.
- New mocked controller regression added to workflow. No dependencies or function removal.

## Executed locally
- New Stage16D3 controller regression passed, including idle/active guards, explicit skip, late audio delta, retained gate and captions, normal vs abnormal drain, no-playback guard. Exact controller extracted and compiled with platform mocks (not native iOS).
- Existing LockedControllerSmoke passed, including prior context, timeout, cancellation, gate and fixture HTTP tests.
- Stage16D2 heartbeat policy 4,023 synthetic assertions passed.
- All 25 production Swift files parsed; 55 Python build-policy tests passed (10+20+9+16).
- Full historical regression plan not rerun. No Xcode build, true microphone, real vendor request, GitHub upload or IPA.

## Reference
Apple AVAudioPlayerNode.stop clears scheduled events; Apple warns not to stop from a playback completion callback. https://developer.apple.com/documentation/avfaudio/avaudioplayernode/stop%28%29 ; https://developer.apple.com/documentation/avfaudio/avaudioplayernode

## Remaining
C-03 is only partially mitigated. Existing ASR/text translation drain and handshake still create unrecorded intervals. Do not implement uncontrolled dual capture or replay paid audio. A bounded local handoff buffer with immutable direction identity, explicit user consent, cancellation/overflow handling, continuous microphone ownership and real-device validation remains needed. Native player stop and callbacks must be validated on device. Proceed with C-03 remaining handoff architecture before declaring resolved; C-04 audio route/echo remains open.
