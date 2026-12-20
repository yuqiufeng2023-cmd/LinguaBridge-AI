# LinguaBridge AI v0.9.11 Build 110 — Stage 10G

Baseline: exact Stage 10F full archive, ZIP CRC and SHA-256 manifest checked before edits. No changes to dependencies, permissions, deployment, signing or build number.

## Reference research
- ICU rule-based number formatting: https://unicode-org.github.io/icu/userguide/format_parse/numbers/rbnf.html
- CLDR numbers: https://www.unicode.org/reports/tr35/tr35-numbers.html
- WMT22 Challenge Set: https://github.com/HwTsc/Challenge-Set-for-MT-Metrics (number, date/time, named entity, unit and affirmation/negation error categories).
- Negation translation analysis: https://aclanthology.org/2020.findings-emnlp.345/
Independent Swift rules; no imported third-party implementation, corpus or model.

## Scope
- Bounded canonical Italian and Chinese whole-euro word grammar to 99,999; support selected joined Italian hundred/thousand forms and space between thousand and remaining value, simplified/traditional Chinese canonical magnitude forms. Reject ambiguous Chinese shortened forms and unsupported Italian spaced forms, numbers above the supported range, and ambiguous/malformed expressions. Chinese shorthand, arbitrary ASR segmentation and spoken decimal words remain unverified/unsupported.
- Complete explicit euro + cent expressions (0–99 cents); compare with written decimal amounts. Do not compare the euro-only tail when a cents expression cannot be parsed. No inference of implied cents, currency conversion or arbitrary amounts in prose.
- Complete single numeric measurement phrase with up to two decimal places. Compare exact scaled values using bounded integer arithmetic for mass, length, liquid volume and duration; accept equivalent metric conversions. Abstain on differing dimensions, ranges, approximation words, multiple quantities and arbitrary prose. Does not detect all unit substitution errors.
- Complete numeric clock phrases, explicit Chinese day period, and 24-hour times. Abstain on potentially ambiguous half-day differences when one side does not specify the period; no general appointment extraction, time zone conversion or colloquial time expressions.
- Five closed semantic families for affirmative/negative contrast (ability, understanding, possibility, permission, agreement). Exact complete statements only; abstain on questions, double negatives, other families and arbitrary sentences. Not general negation understanding.
- The original fixed-language transcription/text translation worker (including auto pair when routed through this worker) now shows a localized advisory marker for measurement/time/polarity differences, preserves original/candidate, and excludes marked candidate from context. No extra API call, automatic correction, dependency or provider change. Native realtime audio translation, other language pairs, OCR and media remain unchanged. Proper-name/street-name transliteration protection is deferred because arbitrary cross-script matching cannot be reliably checked with these rules. An unmarked candidate is not an accuracy guarantee.

## Verification
58 new fixture pairs / 232 bidirectional locale checks, including equivalence, mismatches and abstention. Stage 10F 47 pairs / 188 checks (two changed expectations for newly supported hundred-word amount counts); 10E 6,800 repeated comparisons; 10D 24,000 context-admission cases. Exact production controller with Apple platform mocks/local HTTP fixtures passed, including four new segments/four calls, three marked, subsequent accepted context recovery and history preservation. Swift production syntax parse and shell syntax checks passed. No full historical regression, Xcode/iOS SDK compilation, external API, microphone/device testing, signing or GitHub upload.
