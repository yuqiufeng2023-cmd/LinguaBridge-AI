# LinguaBridge AI v0.9.11 Build 110 — Stage 10F

Baseline: exact Stage 10E archive, ZIP CRC and SHA-256 manifest checked before edits. No new dependencies, permissions, deployment target, signing, or build-number changes.

## Reference research
- Translate Toolkit pofilter number and count checks: https://docs.translatehouse.org/projects/translate-toolkit/en/latest/commands/pofilter_tests.html
- ICU rule-based number formatting and parsing: https://unicode-org.github.io/icu/userguide/format_parse/numbers/rbnf.html
- libpostal separates house_number and road fields: https://github.com/openvenues/libpostal
Independent bounded Swift rules, no third-party code/model imported.

## Changes and limitations
- Closed vocabulary for Italian and simplified/traditional Chinese whole-euro phrases from zero to 99, requiring complete phrase/explicit currency. Compound Italian tens including accent variants supported; no generic spoken-number transcription, hundreds, decimal words, cents combinations, or implied currency.
- Detect differing counts of explicitly labelled EUR amounts only when both sides are completely parsed nonempty simple lists (maximum 16 items). No assumption about unlabelled values, ranges, unsupported word forms, fully absent amounts, list order or semantic roles. Previous written digit check still applies to partially structured sentences as in 10E.
- Compare single explicit civic numbers and simple complete street phrases. Case and whitespace normalized, slash preserved; slash vs no slash abstains. No street-name transliteration, general address extraction, city/postcode, numbered street names, apartment or range matching.
- Compare explicit colon-labelled passport, identity-card or canonical-shape Italian personal tax code strings of same category. Case folded; leading zeros preserved. No checksum, existence, jurisdiction or document validity claim; no VAT inference, multi-token or spoken identifier parsing. Name transliteration remains unverified; existing translation prompt already instructs preservation.
- Source preview suppressed for newly supported facts on fixed-language ASR/text path; final candidate advisory marker localized, raw source and candidate retained, suspect candidate excluded from later context. No extra API call, automatic correction or engine change. Native realtime audio translation, other language pairs, OCR and media untouched. All checks advisory: a matching result does not establish accuracy, and differences may be legitimate. Real ASR errors are outside the checker.

## Verification
47 new fixture pairs, four direction/locale combinations each (188 checks); 10E fixtures updated in two cases for intentional new behavior, 6,800 repeated comparisons passed; 10D 24,000 context admission cases passed; existing LiveSmoke and exact production controller with Apple platform mocks/local HTTP fixtures passed (including 5 segments, 5 calls, 3 warnings, candidate/history preservation and context exclusion). Production Swift syntax parse and shell syntax passed. No full historical suite, Xcode/iOS SDK compilation, signing, real microphone, external API, device test or GitHub upload.
