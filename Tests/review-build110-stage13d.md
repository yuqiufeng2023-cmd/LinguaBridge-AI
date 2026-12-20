# Stage 13D — contextual dialogue quality and isolation

Base: complete Stage 13C archive (607 files), SHA-256 manifest validated before modification.
References: https://github.com/neulab/contextual-mt ; https://aclanthology.org/2021.acl-long.505/ ; https://aclanthology.org/2021.mtsummit-research.17/ . Design ideas only; independent Swift implementation, no copied external code or new dependency.

## Changes
- LockedTranslationContext recognizes eight explicit initial Chinese/Italian topic-change phrase forms, with case/whitespace normalization and boundary punctuation. Reset before reference and prevent older-context retention when recording even without reference. Original utterance and visible captions preserved. Not speaker diarization, not general topic inference.
- TranslationAPI uses complete valid source/target pairs only in spoken mode; rejects whitespace, over-300-character or over-2048-byte fields rather than independently truncating them. Existing nonspoken behavior retained. Existing two-pair/4096-byte/30-second bounds unchanged.
- Spoken multipart requests use reviewed prior context only for first chunk; subsequent chunks cannot inherit unreviewed output. No extra API requests; possible loss of within-segment lexical continuity for uncommon multipart spoken text.
- Chinese–Italian guidance prioritizes current utterance over conflicting context, preserves correction, avoids guessing gender or speaker, distinguishes polite Lei when supported. Prompt behavior/translation quality not measured on actual models.

## Verification
New 13D smoke passed (9 positive topic fixtures, 11 negatives, both directions, payload validity, 6 local HTTP requests); 10D (24,000 admissions), 10I, APISmoke, LockedControllerSmoke, 13A/B/C all passed. Portable review: 25 source syntax, 50 shell scripts, project/plist checks, 8 Swift Package tests passed. No full historical rerun this stage; previous cumulative 121/121 remains historical only. No Xcode/iOS SDK compilation, device tests, real API, latency measurement or GitHub upload.
