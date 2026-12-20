# LinguaBridge AI v0.9.11 Build 110 — Stage 10H

Baseline: exact Stage 10G archive (ZIP CRC and existing SHA-256 manifest checked before edits). No signing, permission, deployment, dependency, provider or version changes.

## Reference research
- Translate Toolkit glossary and consistency concepts: https://docs.translatehouse.org/projects/translate-toolkit/en/stable-3.1.x/guides/creating_a_terminology_list_from_your_existing_translations.html and https://docs.translatehouse.org/projects/translate-toolkit/en/latest/guides/checking_for_inconsistencies.html
- ModernMT contextual glossary design: https://www.modernmt.com/api
- IATE institutional terminology management: https://iate.europa.eu/ (design reference only; no terminology database downloaded or copied).
Independent implementation; the small built-in Chinese/Italian advisory phrases are manually authored, not certified terminology or a guarantee of official equivalence.

## Changes
- Complete spoken decimal EUR expressions: Italian `virgola` with one/two digits or bounded numeral words; Chinese 点/點 plus one/two digits. Existing 0–99,999 whole-value bounds, decimal precision up to cents. Abstain on malformed/unsupported forms instead of comparing trailing euros. No generalized free-form extraction or ASR audio changes.
- Optional public services and banking scenes; 27 manually authored scene-specific entries, including common conversation, medical, travel, business, legal terms. General scene adds no built-in terms. Only relevant hints are attached for Chinese↔Italian to the supported LLM translation request. Latin word boundaries and canonical apostrophe/case matching, simplified/traditional variants; explicit custom terms override identical built-in keys, conflicting directional custom keys are suppressed. Same-script custom references keep legacy behavior. Not a comprehensive glossary or deterministic enforcement; user entries may be sent to selected providers as before. Other language pairs retain existing matching. Google v2, Apple offline translation and native realtime audio translation do not consume these hints.
- Fixed transcription/text translation worker snapshots scene and glossary at session creation and passes same immutable settings for each segment/retry; other scene changes apply to the next session. Adjacent accepted translation context from 10D still applies; marked candidate remains excluded. No new request, although glossary hints may add input tokens.
- LLM fidelity instruction asks to retain source name/street spelling when there is no established translation, rather than inventing a name. No reliable cross-script automatic person-name verification or broad idiom/terminology consistency detection; user-supplied terms or model hints are advisory only.

## Verification
18 decimal fixtures / 72 bidirectional locale checks; 21 direct glossary/snapshot assertions; stage 10D–10G and Feature103/APISmoke targeted regression; exact production controller with Apple platform mocks/local HTTP fixtures (three requests for three segments, one warning, context recovery, request-body verification of frozen scene/glossary); production Swift syntax parse and shell syntax. No full historical regression, Xcode/iOS SDK compilation, live external API, microphone/device testing, signing or GitHub upload.
