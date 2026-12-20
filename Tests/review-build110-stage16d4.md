# Stage 16D-4 — echo and route safety

Baseline: Stage16D3B archive; 739 baseline manifest entries verified before editing. Production change only in Live.swift, plus portable mock and test/CI wiring.

## Implementation
- Apple documents that voiceChat alone does not provide the full voice-specific processing. Enable AVAudioIONode.setVoiceProcessingEnabled(true) for legacy live sessions with synthesized playback, before reading input format, installing tap or starting engine. Verify isVoiceProcessingEnabled and allowed output routes after enabling and after start. Fail closed with an explicit instruction to disable live audio if initialization fails. No change to locked measurement capture or existing text-only capture behavior.
- Centralize existing output allowlist (wired headphones, HFP, A2DP, LE, USB); all route notifications now check current route, not merely device removal. Speaker, receiver, empty or mixed unsafe routes stop active playback sessions including pre-ready capture and draining; no automatic direction switch. Preserve confirmed captions. Also check at scheduling/play, engine configuration change and loss of voice processing while tap installed. Generation guard rejects old playback callbacks. Existing physical-device-loss stop retained for capture even without playback; unowned route notifications ignored.
- These are route-type guards, not a proof of physical privacy: Bluetooth/USB may route to external speakers, and notifications are asynchronous. Cannot guarantee zero emitted frames before the OS delivers a route change. Native AEC quality, processing availability and sample format/timing effects need real device measurements. No new dependency or speaker playback support.

## Verification
- 50 new controller assertions with simulated AVFAudio; production controller extracted for Swift compilation. No real microphone, AEC measurement or remote service.
- 112 Stage16D1 and 4,023 Stage16D2 policy assertions passed. Stage16D3 and 215 Stage16D3B controller assertions passed. Previously timed-out broader LockedControllerSmoke rerun completed with exit 0 using local HTTP fixtures and platform mocks. 55 Python build-policy tests passed (16+9+10+20); all 25 production Swift files parsed. Full historical regression plan not run.

## References
- https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/voicechat
- https://developer.apple.com/documentation/avfaudio/avaudioionode/setvoiceprocessingenabled(_:)
- https://developer.apple.com/documentation/avfaudio/responding-to-audio-route-changes

## Explicit next step: Stage16D-4B (C-03 remains open)
User requests remaining direction-switch capture gap be fixed, not merely mitigated. Review a single-owner capture pipeline that separates old-turn network/text drain from new-turn local PCM admission after the user's explicit direction switch; preserve source/target provenance, bounded duration/bytes, no duplicate upload, stop/discard on ambiguous ownership, route change or cancellation. Do not mix playback into next-turn ASR. Avoid claiming seamless handoff before device tests. Current change does NOT capture speech during old-turn drain. No Xcode build, signing, IPA, native vendor test, or GitHub upload.
