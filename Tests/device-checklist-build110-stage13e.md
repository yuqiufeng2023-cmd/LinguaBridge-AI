# Stage 13E device checklist (not yet executed)
- Build with Xcode iOS 18+ SDK; launch on iOS 18 and 27 device when available.
- Enable experimental streaming. For OpenAI Responses, OpenAI Chat, DeepSeek Chat, Gemini and Claude with authorized keys, compare time to first nonempty preview, final completion, callback counts and frame hitches against 13D; collect multiple runs, same network/model/prompt. Do not log keys or private utterances.
- Test metadata-only initial events, whitespace, slow/fast chunks, pauses and verified final differing from partial; verify final result is complete even without later preview.
- In fixed-language live mode, first safe preview appears promptly, rapid updates coalesce, no label-only empty preview; fact-sensitive utterances and automatic bilingual mode retain final-only behavior.
- Stop/clear/restart during stream, switch source/provider, revoke authorization, timeout/429/503/truncation; no stale output, unconfirmed save/read-aloud or duplicate request; test multipart and secret-like split chunks with synthetic fixtures only.
- Compare CPU, power and UI rendering; verify nonstream mode and native audio-to-audio, video, OCR unaffected.
