# LinguaBridge AI v0.9.11 Build 110 — Stage 10L

Baseline: full Stage 10K ZIP; CRC and SHA-256 manifest checked before edits. No signing, permission, dependency or project settings changes.

## References and scope
WMT MT evaluation segment-level error detection (https://www2.statmt.org/wmt26/mteval-subtask1.html), DFKI contrastive test suite (https://github.com/DFKI-NLP/mt-testsuite), and negation analysis (https://nlp.cs.gmu.edu/publication/hossain-20-emnlpfindings/). Independent Swift rules and original Italian/Chinese fixtures, no copied implementation or corpus. Not a general grammatical parser or translation quality model.

## Changes
Ten closed groups compare only complete explicitly recognized Italian/Chinese statements with opposing temporal, completion, obligation, certainty, conditional or polarity states. Both sides must match the same group; unsupported paraphrases, ellipses, questions, multiline and ambiguous forms abstain. A suspected mismatch is advisory: existing source/target language and credential guards take priority, candidate is preserved if allowed, and rolling context is reset. Recognized sources use final-only preview, no additional API requests or waits. Spoken LLM text prompt preserves time/aspect, negative concord, obligation vs prohibition, conditions, uncertainty and reported information; no fabricated diagnosis, legal status or commitments. Additional prompt tokens and delayed first preview are possible. Other translation paths (native realtime, Apple offline, general text, video) unchanged. No general tense or double-negative detector; limited contrast matches cannot establish translation accuracy.

## Verification
40 contrast and 44 equivalence/abstention direction checks, preview/scope/localization, Stage 10J/K standalone regression, existing controller mock suite including 10E–10L (4 requests / 4 segments for new test), production Swift syntax and shell syntax. Initial test identified fullwidth comma normalization; fixed. Controller test initially had a duplicate local fixture name; renamed and reran successfully. No full historical regression, Xcode/iOS SDK compilation, live API, real microphone, device test or GitHub push. Next: Stage 11 advanced feature integration and native lifecycle audit rather than adding more ad hoc language rules.
