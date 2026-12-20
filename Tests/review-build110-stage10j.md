# LinguaBridge AI v0.9.11 Build 110 — Stage 10J

Baseline: recovered exact Stage 10I full ZIP (CRC and SHA-256 manifest checked).

## Reference research
Translate Toolkit pofilter numerical consistency checks (https://docs.translatehouse.org/projects/translate-toolkit/en/latest/commands/pofilter_tests.html) and SimulStreaming's incremental confirmed/unconfirmed output (https://github.com/ufal/SimulStreaming). Design reference only; independently written Swift, no imported code or dependency.

## Changes
Directional advisory for incomplete translated fact labels. If a valid source amount/list, single labeled phone, single numeric date, complete house number, supported document identifier, or complete clock time was parsed, and the entire target is a known matching bare field label (with optional trailing colon/ellipsis/period), report possible omission. This is intentionally conservative: no general missing-number detection; unknown paraphrases, unsupported numbers, mismatched document types, questions and implicit units abstain. A warning does not prove a translation error. Preserve original and candidate, localize the warning, exclude candidate from subsequent rolling context, and continue translation without adding API calls, retries, or delay. Existing fact preview policy applies. No change to native realtime audio, Apple offline, settings, signing, deployment or other translation paths.

## Verification
16 positive directional fixtures, reverse abstention, 14 additional abstention cases, preview guards and localized marker; 10D–10I targeted regressions; exact production controller with Apple mocks and local HTTP URLProtocol confirms warning, source and candidate retention, context invalidation and recovery, four requests for four segments. Swift production syntax and shell syntax checks. First combined test command exceeded time limit after 10H; 10I, 10J and controller subsequently passed separately. No full historical regression, Xcode/iOS SDK compilation, live API, real microphone, device test, or GitHub upload.
