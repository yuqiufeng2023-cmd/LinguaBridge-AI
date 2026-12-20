# LinguaBridge AI v0.9.11 Build 110 — Stage16I4Fix5

## Scope and implementation
- Base: Stage16I4Fix4 verified against its SHA-256 manifest (1505 entries). Focused user-selected issue: dual-direction physical microphone continuity. No version bump, feature removal, dependency, push, or native build.
- Before: explicit immediate reverse closed old admission, removed the physical tap, installed another tap, and kept the engine. A hardware/callback gap remained possible.
- Now: `LiveCaptureRouter` selects one endpoint and admits the callback under a short lock. Conversion occurs outside the routing lock. Immediate reverse creates its independent converter/stream/budget first while old capture continues; then swaps the endpoint without removing the physical tap or stopping/restarting the engine. Previously admitted callbacks finish with their original endpoint; the old gate drains only after its callbacks exit. Old and next session accounting, credentials, converters and PCM streams remain isolated. One tap is shared, not two simultaneous microphones or two live sockets. The capture boundary is the endpoint swap, not the precise time of the UI touch; buffers straddling a language switch are not automatically split by speaker/language.
- Physical tap retirement clears its own router before removal. A subsequently installed tap gets a new router, so delayed old callbacks cannot target a new capture. Stop and cancellation keep existing ownership, route/AEC, explicit user-start and no network replay constraints. The 60-second pre-handshake staging and 15-second maximum inherited handshake budget are unchanged. A late reverse after the old physical tap already stopped may legitimately require a new tap; unverified routes still use conservative serial fallback. No additional storage of microphone audio.
- References for independently implemented architectural ideas: Apple AVAudioNode installTap (one tap per bus), https://developer.apple.com/documentation/AVFAudio/AVAudioNode/installTap%28onBus%3AbufferSize%3Aformat%3Ablock%3A%29 ; Ferpajr realtime-voice-translator https://github.com/Ferpajr/realtime-voice-translator (separate capture/segmentation/processing queues); xieyuanqing vtuber-live-translate https://github.com/xieyuanqing/vtuber-live-translate (capture independent from provider/transport). No third-party code copied.
- Production changes: Live.swift, LiveProtocol.swift. Historical D4B and D7 smoke expectations updated for intentional one-tap behavior; D7 still checks late handoff retires old physical callback, and D4B checks late callback after final Stop. New test integrated into CI final shard. Original 135-item audit tracker preserved.

## Executed on Linux (all listed exit 0)
| Group | Result |
|---|---|
| New Fix5 | 11 assertions including a real blocked concurrent old callback and 1000 sequential endpoint replacements; exact sequence comparison, cancellation and stale router |
| D3B | 215 assertions |
| D4B | 12098 assertions; tagged simulated PCM, actual controller extracted from production source, exact single physical tap installation, old/new isolation, retained owner |
| D5 | 188 assertions; simulated lifecycle |
| D7 | 138 assertions; OpenAI/Gemini mock headset and HFP paths, immediate and late reverse, playback completion, route and AEC failures |
| Fix4 | 9493 assertions; bounded staging |
| H2 | strict portable concurrency typecheck and portable race smoke |
| Swift frontend parse | 26 production Swift files |

Counts include repeated fragment assertions. The native controller is exercised against simulated AVFAudio; Swift frontend parse is not a native iOS typecheck or build. Logs and exit statuses are in `Tests/stage16i4fix5-evidence/`. All 176 original groups have not been rerun on this modified version.

## Remaining validation
- The code removes deliberate tap removal/reinstallation from eligible immediate reverse; it does not prove a zero hardware sample gap. Real callbacks may be delayed or dropped by iOS, Bluetooth and route changes. Boundary timestamp accounting is per pipe; cross-turn hardware continuity must be measured externally on a real device. Native Xcode compilation and real API/IPA tests still pending.
- Device acceptance: Chinese/Italian explicit alternating turns with screen text only; then wired and Bluetooth HFP playback; start speech just at and shortly after switching; compare reference recording and per-turn audio, timestamps, order and absence of duplicate/incorrect-direction frames. Verify repeated switches, cancellation, app foreground/background, phone call, headset removal, slow handshake, timeout, and no mic indicator after Stop. Do not claim gapless after user has already stopped or during route/device interruption.
- Remaining work: corrupt configuration recovery, OCR/Speech blocking and PiP release; full post-fix regression, native build and physical device validation.
