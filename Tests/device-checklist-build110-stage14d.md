# Stage 14D device / live service checklist (not executed)
- Confirm normal Chinese/Italian responses with each configured OpenAI Responses, OpenAI-compatible Chat, DeepSeek, Gemini, Claude and private local model; test both streaming and non-streaming without sharing credentials.
- Confirm normal reasoning output remains hidden; check valid gateway legacy formats, explicit truncated/refused responses, multi-candidate responses and unexpected tools/media are handled without saving partial final text.
- Confirm invalid model, insufficient quota, 429/503 and network interruption do not increase existing replay limits; compare API usage receipts.
- Exercise engine switching, cancellation and Apple Translation offline language-pack errors (not modified in 14D).
- Re-run prior 14A/B, locked controller, stream transport and portable review, then compile with Xcode and verify actual device behavior.
