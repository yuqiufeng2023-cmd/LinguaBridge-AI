# Stage 16D-2 — WebSocket and capture liveness

Baseline: Stage16D1 review archive; 727 baseline hashes verified in prior extraction. Two production files changed, Live.swift and LiveProtocol.swift.

## Changes
- Start a per-generation heartbeat only after successful protocol handshake and capture setup, in both native and Locked modes. Probe every 15 seconds, with a single outstanding token and 8-second pong deadline. Use monotonic uptime, 1-second watchdog ticks, socket identity and generation guards. Ignore stale/duplicate callbacks; no checked continuation around sendPing. Stop heartbeat during transport teardown and playback-only drain.
- Heartbeat failures use existing transport failure policy; native mode may retry only within existing configured retry budget; Locked mode preserves confirmed results and stops, not automatic replay. No new audio replay or automatic charging path. A pong is transport evidence, not proof of working ASR.
- Native mode records converted capture bytes and last capture, stops after four seconds without PCM; Locked keeps its existing capture/commit watchdog. Native mode warns after 30 seconds without any incoming application message; silence can be normal and is not a reason to reconnect. Incoming messages clear warning. This is not a semantic ASR progress detector.
- Added direct portable policy tests and CI regression step. No dependency added; no UI feature removed.

## Executed locally
- 4,023 deterministic heartbeat-policy assertions (including 1,000 repeated probe cycles): pass. No real WebSocket.
- Stage16D1 synthetic weak-audio tests (112 assertions): pass.
- Locked controller smoke: pass; extracted controller with platform mocks and local fixture HTTP, not actual iOS network/AVFoundation.
- 25 production Swift files parsed; 55 Python build-policy tests pass (16+9+10+20).
- Full historical regression plan not rerun.

## Reference
Apple URLSessionWebSocketTask.sendPing(pongReceiveHandler:): https://developer.apple.com/documentation/foundation/urlsessionwebsockettask/sendping(pongreceivehandler:)

## Remaining
Native Apple WebSocket ping/pong, half-open cellular/Wi-Fi handoff, server replies while application processing is stalled, and timing under main-actor contention must be verified on device. No Xcode build, signing, real vendor request, GitHub upload, or IPA. C-02 partially addressed; C-07/D-07 remain open (provider close/goAway, locked recovery). Next: Stage16D-3 direction transition and capture buffering; do not silently replay ambiguous paid audio.
