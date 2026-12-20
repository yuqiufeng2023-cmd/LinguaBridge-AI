# Consolidated 6 — CI / regression gate repair

Baseline: v0.9.11 Build 110 Consolidated 5, 1,980 original files. Scope: U-02 / U-28 (CB-05 / CB-08), no production Swift changes.

## Changes
- Unified regression plan: 176 → 205 groups (24 Stage16 fixes and 5 consolidated smoke tests), all historical commands retained.
- GitHub Actions plan job validates inventory and emits dynamic matrix (10 shards at 22 groups max); all handwritten tail calls removed. Build still depends on successful regressions.
- Native XCTest gate derives expected count from source, preserves 8 named mandatory tests, rejects missing/partial/failed/skipped counts and missing success marker. Real native execution remains required.
- Policy test coverage now includes growing plan, duplicate keys, incomplete native execution, future native tests and deletion of mandatory tests.

## Local execution evidence
- Regression management: 23/23; release bundle policy: 31/31; SDK preflight fixtures: 9/9; dependency policy: 22/22 (85 Python tests).
- Swift portable XCTest: 8/8; actual unified final shard offset 198: 7/7 groups.
- Original source baseline intact: 5 existing infrastructure files modified, 2 scripts added, none removed. Production source, extension and Xcode project byte-identical.

## Boundaries
No actual GitHub workflow dispatch, full 205-group execution, macOS/Xcode native build/test, signing, iPhone, or real provider API execution. This is local code-level repair, not end-to-end release approval. Other U items are unchanged.
